
# claude-rc: run `claude remote-control` inside a bubblewrap sandbox, then clean up its bridge worktrees.
#
# Run it from a project directory with the devshell already loaded (direnv). Nothing is re-evaluated here.
#
# What the sandbox sees:
#   - the project directory (rw), plus the git common dir if the project is itself a worktree
#   - folders from the project's .claude/settings{,.local}.json, but only those that resolve to somewhere under
#     $CODE_HOME (default ~/Projects): permissions.additionalDirectories (rw), and allow Read(<folder>) rules for
#     folders outside the project (ro)
#   - the nix closure of: claude, the /nix/store entries of PATH, any store paths referenced by passed-through
#     environment variables, and a fixed baseline toolset
#   - a separate home at $XDG_STATE_HOME/claude-rc/home, mounted at the real $HOME path, with only the real
#     ~/.claude/.credentials.json bound into it
#   - a minimal /etc, /proc, /dev, a private /tmp and the network
#
# Environment passthrough: variables whose value references /nix/store (minus desktop/session noise), plus
# terminal and locale variables. Devshell variables that don't reference the store are not passed through.
#
# Per-project files live under $XDG_STATE_HOME/claude-rc/projects: in <path>/ for the project at $CODE_HOME/<path>,
# else in default/. Each file is looked up on its own, and the first copy found is used whole (never merged):
#   - gitlab-token: the GitLab token for git push, glab and the GitLab MCP
#   - github-token: the GitHub token for git push, gh and the GitHub MCP
#   - atlassian-token: the Atlassian service account API key, or a personal API token if an email is configured
#   - circleci-token: the CircleCI personal API token for the circleci CLI and its MCP
#   - sonarqube-token: the SonarQube Cloud user token for the SonarQube MCP
#   - newrelic-token: the New Relic User API key (NRAK-...) for the New Relic MCP
# A linked worktree inside its main worktree uses the main worktree's <path>. Each token is read only when its MCP is
# enabled in the nix configuration, and claude-rc fails to start if an enabled MCP has no token.
#
# The AWS MCP proxy runs on the host, outside the sandbox, with the host's AWS credentials. Only a unix socket to it
# is mounted at /run/claude-rc/aws.sock, so ~/.aws and AWS_* variables never enter the sandbox.
#
# Why AWS is brokered but the forge tokens are not: ~/.aws holds many login profiles, and the sandbox may use only an
# allowed subset of them (the proxy's --profile list), so the credentials must stay outside. Each forge token is one
# dedicated bot token, and gh, glab and git push inside the sandbox need it directly, so it must be inside anyway.
#
# Set CLAUDE_RC_SHELL=1 to run bash in the sandbox instead of claude; arguments go to bash (for debugging).

die() {
	echo "claude-rc: $*" >&2
	exit 1
}

project="$PWD"
state="${XDG_STATE_HOME:-$HOME/.local/state}/claude-rc"
fake_home="$state/home"
real_credentials="$HOME/.claude/.credentials.json"
# Where the AWS MCP proxy's socket folder is mounted inside the sandbox.
aws_sandbox_dir="/run/claude-rc"

toplevel="$(git -C "$project" rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z $toplevel || $(realpath "$toplevel") != "$(realpath "$project")" ]]; then
	die "run claude-rc from the root of a git working tree"
fi

code_home=""
code_root="${CODE_HOME:-$HOME/Projects}"
if [[ -d $code_root ]]; then
	code_home="$(realpath "$code_root")"
fi

# --- Per-project state ---

# The project's path under $CODE_HOME, or empty outside it. A linked worktree inside its main worktree (such as a
# Claude bridge worktree) uses the main worktree's path. A bare repository has no main worktree.
project_key=""
key_dir="$(realpath "$project")"
main_worktree="$(git -C "$project" worktree list --porcelain | awk '
	NR == 1 { path = substr($0, 10) }
	/^bare$/ { bare = 1 }
	/^$/ { exit }
	END { if (!bare) print path }
')"
if [[ -n $main_worktree ]]; then
	main_worktree="$(realpath "$main_worktree")"
	if [[ $key_dir == "$main_worktree"/* ]]; then
		key_dir="$main_worktree"
	fi
fi
if [[ -n $code_home && $key_dir == "$code_home"/* ]]; then
	project_key="${key_dir#"$code_home"/}"
	if [[ $project_key == default || $project_key == default/* ]]; then
		die "$key_dir clashes with the defaults in $state/projects/default; move or rename the project"
	fi
fi

# Prints the path of a per-project file: the project's copy if it exists, else the default copy, else nothing.
state_file() {
	local name="$1" dir
	local dirs=("$state/projects/default")
	if [[ -n $project_key ]]; then
		dirs=("$state/projects/$project_key" "${dirs[@]}")
	fi
	for dir in "${dirs[@]}"; do
		if [[ -e $dir/$name ]]; then
			echo "$dir/$name"
			return 0
		fi
	done
	return 0
}

claude_bin="$(command -v claude || true)"
[[ -n $claude_bin ]] || die "claude not found on PATH"
claude="$(realpath "$claude_bin")"
[[ $claude == /nix/store/* ]] || die "claude must come from the nix store, found $claude"
[[ -f $real_credentials ]] || die "$real_credentials not found; log in with claude first"

store_path_re='/nix/store/[a-z0-9]{32}-[^/:[:space:]"]+'

# --- Environment passthrough and closure roots ---

host_path="${PATH#"$WRAPPER_PATH":}"
args=(--clearenv)
roots=("$claude")

while IFS= read -r -d '' entry; do
	name="${entry%%=*}"
	value="${entry#*=}"
	case "$name" in
	TERM | COLORTERM | LANG | LC_* | TZ | TZDIR)
		args+=(--setenv "$name" "$value")
		continue
		;;
	PATH | HOME | USER | SHELL | PWD | OLDPWD | _ | SHLVL | TMPDIR | \
		SSL_CERT_FILE | NIX_SSL_CERT_FILE | GIT_* | DIRENV_* | XDG_* | DBUS_* | SSH_* | GIO_* | GTK_* | GDK_* | \
		QT_* | NIXPKGS_QT* | KDE_* | KPACKAGE_* | XCURSOR_* | CUPS_* | DESKTOP_SESSION | DISPLAY | WAYLAND_* | CLAUDE_RC_* | CLAUDECODE | CLAUDE_CODE_* | ANTHROPIC_* | DISABLE_* | AWS_*)
		continue
		;;
	esac
	if [[ $value == */nix/store/* ]]; then
		args+=(--setenv "$name" "$value")
		while IFS= read -r p; do roots+=("$p"); done < <(grep -oE "$store_path_re" <<<"$value" || true)
	fi
done < <(env -0)

sandbox_path="$(dirname "$claude")"
IFS=: read -r -a path_entries <<<"$host_path"
for entry in "${path_entries[@]}"; do
	if [[ $entry == /nix/store/* ]]; then
		sandbox_path+=":$entry"
		while IFS= read -r p; do roots+=("$p"); done < <(grep -oE "$store_path_re" <<<"$entry" || true)
	fi
done
sandbox_path+=":$BASELINE_PATH"

existing_roots=()
for p in "${roots[@]}"; do
	[[ -e $p ]] && existing_roots+=("$p")
done

mapfile -t closure < <(
	{
		nix-store --query --requisites "${existing_roots[@]}"
		cat "$BASELINE_CLOSURE"
	} | sort -u
)

for p in "${closure[@]}"; do
	args+=(--ro-bind "$p" "$p")
done

# --- Sandbox home ---

mkdir -p "$fake_home/.claude" "$fake_home/.ssh"
chmod 700 "$state" "$fake_home/.ssh"

signing_key="$fake_home/.ssh/id_ed25519_signing"
if [[ ! -f $signing_key ]]; then
	ssh-keygen -q -t ed25519 -N '' -C "$GIT_EMAIL" -f "$signing_key"
	echo "claude-rc: generated a commit signing key. Register it as a signing key for the bot account:" >&2
	cat "$signing_key.pub" >&2
fi

# Prints the path of a token file for an enabled MCP server, or fails with instructions to provide one. The option name
# under dotfiles.claude-rc.mcp defaults to the lowercased display name.
require_token() {
	local name="$1" what="$2" option="${3:-${2,,}}" file
	file="$(state_file "$name")"
	if [[ -z $file ]]; then
		{
			echo "claude-rc: the $what MCP server is enabled, but no $name file was found."
			echo "claude-rc: put the token in one of these files, and make it readable only by you (chmod 600):"
			[[ -z $project_key ]] || echo "claude-rc:   $state/projects/$project_key/$name (this project only)"
			echo "claude-rc:   $state/projects/default/$name (every project)"
			echo "claude-rc: or disable dotfiles.claude-rc.mcp.${option}.enable in your home-manager configuration."
		} >&2
		exit 1
	fi
	echo "claude-rc: using $what token $file" >&2
	echo "$file"
}

if [[ -n $MCP_GITLAB ]]; then
	token_file="$(require_token gitlab-token GitLab)"
	# glab only sends an env-var token to GITLAB_HOST or hosts in its (empty, here) config file.
	args+=(--setenv GITLAB_TOKEN "$(<"$token_file")" --setenv GITLAB_HOST "$GITLAB_HOST")
fi

if [[ -n $MCP_GITHUB ]]; then
	token_file="$(require_token github-token GitHub)"
	# gh reads GITHUB_TOKEN for github.com; the git credential helper and the GitHub MCP read it too.
	args+=(--setenv GITHUB_TOKEN "$(<"$token_file")")
fi

if [[ -n $MCP_ATLASSIAN ]]; then
	token_file="$(require_token atlassian-token Atlassian)"
	# The whole Authorization header value, which claude expands into the Atlassian MCP's headers.
	if [[ -n $ATLASSIAN_EMAIL ]]; then
		atlassian_auth="Basic $(printf '%s:%s' "$ATLASSIAN_EMAIL" "$(<"$token_file")" | base64 -w0)"
	else
		atlassian_auth="Bearer $(<"$token_file")"
	fi
	args+=(--setenv ATLASSIAN_AUTHORIZATION "$atlassian_auth")
fi

if [[ -n $MCP_CIRCLECI ]]; then
	token_file="$(require_token circleci-token CircleCI)"
	# The circleci CLI reads CIRCLE_TOKEN and CIRCLE_HOST before its own config file. Its update check is pointless for
	# a nix-store binary, and its telemetry would report every MCP tool call.
	args+=(
		--setenv CIRCLE_TOKEN "$(<"$token_file")"
		--setenv CIRCLE_NO_UPDATE_CHECK 1
		--setenv CIRCLE_NO_TELEMETRY 1
	)
	[[ -z $CIRCLECI_HOST ]] || args+=(--setenv CIRCLE_HOST "$CIRCLECI_HOST")
fi

if [[ -n $MCP_SONARQUBE ]]; then
	token_file="$(require_token sonarqube-token SonarQube)"
	args+=(--setenv SONARQUBE_TOKEN "$(<"$token_file")")
fi

if [[ -n $MCP_NEWRELIC ]]; then
	token_file="$(require_token newrelic-token "New Relic" newrelic)"
	args+=(--setenv NEW_RELIC_API_KEY "$(<"$token_file")")
fi

if [[ -n $MCP_AWS && ! -d $HOME/.aws && -z ${AWS_ACCESS_KEY_ID:-} ]]; then
	{
		echo "claude-rc: the AWS MCP server is enabled, but no AWS credentials were found."
		echo "claude-rc: configure them on this computer with 'aws configure' or 'aws sso login' (which write ~/.aws),"
		echo "claude-rc: or set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY before you run claude-rc."
		echo "claude-rc: or disable dotfiles.claude-rc.mcp.aws.enable in your home-manager configuration."
	} >&2
	exit 1
fi

# Enforced on every launch so a session can't persistently re-enable synced services.
claude_json="$fake_home/.claude.json"
[[ -s $claude_json ]] || echo '{}' >"$claude_json"
# shellcheck disable=SC2016 # ${GITLAB_TOKEN} and the other ${...} tokens are expanded by claude, not the shell.
jq --arg gitlab "$MCP_GITLAB" --arg url "$GITLAB_API_URL" --arg profile "$GITLAB_PROFILE" \
	--arg github "$MCP_GITHUB" --arg toolsets "$GITHUB_TOOLSETS" \
	--arg aws "$MCP_AWS" --arg aws_socket "$aws_sandbox_dir/aws.sock" \
	--arg atlassian "$MCP_ATLASSIAN" --arg atlassian_url "$ATLASSIAN_MCP_URL" \
	--arg circleci "$MCP_CIRCLECI" \
	--arg sonarqube "$MCP_SONARQUBE" --arg sonarqube_url "$SONARQUBE_MCP_URL" --arg sonarqube_org "$SONARQUBE_ORG" \
	--arg sonarqube_read_only "$SONARQUBE_READ_ONLY" --arg sonarqube_toolsets "$SONARQUBE_TOOLSETS" \
	--arg newrelic "$MCP_NEWRELIC" --arg newrelic_url "$NEWRELIC_MCP_URL" --arg newrelic_tags "$NEWRELIC_INCLUDE_TAGS" '
	.mcpServers = {}
	+ (if $gitlab == "" then {} else {
		gitlab: {
			type: "stdio",
			command: "gitlab-mcp",
			args: ["stdio"],
			env: (
				{ GITLAB_API_URL: $url, GITLAB_TOKEN: "${GITLAB_TOKEN}" }
				+ (if $profile == "" then {} else { GITLAB_PROFILE: $profile } end)
			)
		}
	} end)
	# The proxy runs outside the sandbox (see "AWS MCP proxy" below); this only connects to its socket.
	+ (if $aws == "" then {} else {
		aws: {
			type: "stdio",
			command: "socat",
			args: ["STDIO", ("UNIX-CONNECT:" + $aws_socket)]
		}
	} end)
	# GitHub hosts this MCP server, so no local package is needed.
	+ (if $github == "" then {} else {
		github: {
			type: "http",
			url: "https://api.githubcopilot.com/mcp/",
			headers: (
				{ Authorization: "Bearer ${GITHUB_TOKEN}" }
				+ (if $toolsets == "" then {} else { "X-MCP-Toolsets": $toolsets } end)
			)
		}
	} end)
	# Atlassian hosts this MCP server. A token in the header avoids the OAuth browser flow.
	+ (if $atlassian == "" then {} else {
		atlassian: {
			type: "http",
			url: $atlassian_url,
			headers: { Authorization: "${ATLASSIAN_AUTHORIZATION}" }
		}
	} end)
	# Each tool call runs a circleci CLI command, which reads CIRCLE_TOKEN from the environment.
	+ (if $circleci == "" then {} else {
		circleci: {
			type: "stdio",
			command: "circleci",
			args: ["mcp", "start"],
			env: { CIRCLE_TOKEN: "${CIRCLE_TOKEN}" }
		}
	} end)
	# SonarSource hosts this MCP server. Each optional header replaces part of the server default, so an unset option
	# sends no header at all.
	+ (if $sonarqube == "" then {} else {
		sonarqube: {
			type: "http",
			url: $sonarqube_url,
			headers: (
				{ Authorization: "Bearer ${SONARQUBE_TOKEN}" }
				+ (if $sonarqube_org == "" then {} else { SONARQUBE_ORG: $sonarqube_org } end)
				+ (if $sonarqube_read_only == "" then {} else { SONARQUBE_READ_ONLY: "true" } end)
				+ (if $sonarqube_toolsets == "" then {} else { SONARQUBE_TOOLSETS: $sonarqube_toolsets } end)
			)
		}
	} end)
	# New Relic hosts this MCP server. A User API key in the header avoids the OAuth browser flow.
	+ (if $newrelic == "" then {} else {
		newrelic: {
			type: "http",
			url: $newrelic_url,
			headers: (
				{ "api-key": "${NEW_RELIC_API_KEY}" }
				+ (if $newrelic_tags == "" then {} else { "include-tags": $newrelic_tags } end)
			)
		}
	} end)
' "$claude_json" >"$claude_json.tmp"
mv "$claude_json.tmp" "$claude_json"

settings_json="$fake_home/.claude/settings.json"
[[ -s $settings_json ]] || echo '{}' >"$settings_json"
jq '
	del(.enabledPlugins, .extraKnownMarketplaces)
	| .disableClaudeAiConnectors = true
	| .syncClaudeAiSkills = false
	| .syncClaudeAiPlugins = false
' "$settings_json" >"$settings_json.tmp"
mv "$settings_json.tmp" "$settings_json"

[[ -e $fake_home/.claude/.credentials.json ]] || touch "$fake_home/.claude/.credentials.json"

# --- Mounts ---

# Working folders, as "rw <path>" or "ro <path>": the project, its additional directories and read-only sibling
# folders, plus the git common dir of each where it lives elsewhere.
mounts=("rw $project")

git_common_dir="$(git -C "$project" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
if [[ -n $git_common_dir && $git_common_dir != "$project"/* ]]; then
	mounts+=("rw $git_common_dir")
fi

# Extra folders come from the project's own settings, which are writable from inside the sandbox, so only folders
# that resolve (symlinks included) to somewhere strictly under $CODE_HOME (default ~/Projects) are mounted:
#   - permissions.additionalDirectories: read-write
#   - allow Read(<folder>) rules for folders outside the project: read-only
settings_files=("$project/.claude/settings.json" "$project/.claude/settings.local.json")

# Resolves a configured path to an existing folder under $CODE_HOME, or prints nothing.
resolve_extra() {
	local resolved
	resolved="$(realpath -e -- "$1" 2>/dev/null || true)"
	if [[ -n $code_home && -n $resolved && -d $resolved && $resolved == "$code_home"/* ]]; then
		echo "$resolved"
	fi
}

# Adds a folder and, if it lives elsewhere and is also under $CODE_HOME, its git common dir.
add_mount() {
	local mode="$1" dir="$2" common
	mounts+=("$mode $dir")
	common="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
	if [[ -n $common && $common != "$dir"/* ]]; then
		common="$(resolve_extra "$common")"
		if [[ -n $common ]]; then
			mounts+=("$mode $common")
		else
			echo "claude-rc: not mounting git dir for $dir: it is outside $code_root" >&2
		fi
	fi
}

mapfile -t extra_dirs < <(
	for f in "${settings_files[@]}"; do
		[[ -f $f ]] && jq -r '.permissions.additionalDirectories[]? | strings' "$f" 2>/dev/null
	done | sort -u
)

for dir in "${extra_dirs[@]}"; do
	# shellcheck disable=SC2088 # matching a literal tilde, not expanding one
	case "$dir" in
	"~") dir="$HOME" ;;
	"~/"*) dir="$HOME/${dir#"~/"}" ;;
	/*) ;;
	*) dir="$project/$dir" ;;
	esac
	resolved="$(resolve_extra "$dir")"
	if [[ -z $resolved ]]; then
		echo "claude-rc: not mounting additional directory $dir: it must be an existing folder under $code_root" >&2
		continue
	fi
	add_mount rw "$resolved"
done

# Read rules use Claude's path anchors: //abs is absolute, ~/ is home, and /path, ./path or path are relative to the
# project. A trailing /** or /* is allowed; anything else with glob characters is not a plain folder and is skipped.
mapfile -t read_rules < <(
	for f in "${settings_files[@]}"; do
		[[ -f $f ]] && jq -r '.permissions.allow[]? | strings | capture("^Read\\((?<p>.+)\\)$").p' "$f" 2>/dev/null
	done | sort -u
)

for rule in "${read_rules[@]}"; do
	dir="$rule"
	dir="${dir%/\*\*}"
	dir="${dir%/\*}"
	[[ $dir == *[\*\?\[]* ]] && continue
	# shellcheck disable=SC2088 # matching a literal tilde, not expanding one
	case "$dir" in
	"~") dir="$HOME" ;;
	"~/"*) dir="$HOME/${dir#"~/"}" ;;
	//*) dir="/${dir#//}" ;;
	/*) dir="$project$dir" ;;
	*) dir="$project/${dir#./}" ;;
	esac
	resolved="$(realpath -e -- "$dir" 2>/dev/null || true)"
	# Files, and folders inside the project, are covered by the project mount already.
	[[ -n $resolved && -d $resolved ]] || continue
	[[ $resolved == "$project" || $resolved == "$project"/* ]] && continue
	if [[ -z $(resolve_extra "$resolved") ]]; then
		echo "claude-rc: not mounting Read($rule): it must be a folder under $code_root" >&2
		continue
	fi
	add_mount ro "$resolved"
done

args+=(
	--unshare-all
	--share-net
	--die-with-parent
	--proc /proc
	--dev /dev
	--tmpfs /tmp
	--symlink "$SANDBOX_SH" /bin/sh
	--symlink "$SANDBOX_ENV" /usr/bin/env
	--bind "$fake_home" "$HOME"
	--bind "$real_credentials" "$HOME/.claude/.credentials.json"
)

# bwrap creates mount points for folders under $HOME inside the sandbox home, which is a real folder on disk. Cover
# each top-level folder they live in with a tmpfs so those mount points don't pile up there, where every later
# session (in any project) would see the names of earlier projects as empty folders.
declare -A home_tops=()
for m in "${mounts[@]}"; do
	dir="${m#* }"
	if [[ $dir == "$HOME"/* ]]; then
		rel="${dir#"$HOME"/}"
		home_tops["${rel%%/*}"]=1
	fi
done
for top in "${!home_tops[@]}"; do
	case "$top" in
	.claude | .claude.json | .ssh) ;;
	*) args+=(--tmpfs "$HOME/$top") ;;
	esac
done

# Parents before children, so a folder nested inside another mount isn't hidden by it. Where the same folder is
# listed twice, read-write wins.
declare -A mount_mode=()
for m in "${mounts[@]}"; do
	mode="${m%% *}"
	dir="${m#* }"
	if [[ ${mount_mode[$dir]:-} != rw ]]; then
		mount_mode[$dir]="$mode"
	fi
done
mapfile -t mount_order < <(for dir in "${!mount_mode[@]}"; do printf '%d\t%s\n' "${#dir}" "$dir"; done | sort -n | cut -f2-)
for dir in "${mount_order[@]}"; do
	if [[ ${mount_mode[$dir]} == rw ]]; then
		args+=(--bind "$dir" "$dir")
	else
		args+=(--ro-bind "$dir" "$dir")
	fi
done

# Editable from outside the sandbox only, so a session can't rewrite its own instructions.
if [[ -f $fake_home/.claude/CLAUDE.md ]]; then
	args+=(--ro-bind "$fake_home/.claude/CLAUDE.md" "$HOME/.claude/CLAUDE.md")
fi

for f in passwd group hosts resolv.conf nsswitch.conf localtime; do
	if [[ -e /etc/$f ]]; then
		args+=(--ro-bind "$(realpath "/etc/$f")" "/etc/$f")
	fi
done

# TZ names are resolved against TZDIR, which may be a symlink outside the store (e.g. /etc/zoneinfo on NixOS).
if [[ -n ${TZDIR:-} && -e $TZDIR ]]; then
	args+=(--ro-bind "$(realpath "$TZDIR")" "$TZDIR")
fi

args+=(
	--setenv HOME "$HOME"
	--setenv USER "${USER:-$(id -un)}"
	--setenv PATH "$sandbox_path"
	--setenv SHELL "$SANDBOX_SH"
	--setenv ENABLE_CLAUDEAI_MCP_SERVERS false
	--setenv SSL_CERT_FILE "$SANDBOX_CACERT"
	--setenv NIX_SSL_CERT_FILE "$SANDBOX_CACERT"
	--setenv GIT_CONFIG_GLOBAL "$SANDBOX_GITCONFIG"
	--setenv GIT_CONFIG_COUNT 1
	--setenv GIT_CONFIG_KEY_0 user.signingKey
	--setenv GIT_CONFIG_VALUE_0 "$HOME/.ssh/id_ed25519_signing"
	--chdir "$project"
)

# --- Run ---

aws_host_dir=""
aws_listener=""

# shellcheck disable=SC2329 # invoked via trap
cleanup() {
	shopt -s nullglob
	local wt
	for wt in "$project"/.claude/worktrees/bridge-*; do
		git -C "$project" worktree remove "$wt" >/dev/null 2>&1 || true
	done
	# Proxies already started for a session exit on their own when the sandbox closes its end of the socket.
	[[ -z $aws_listener ]] || kill "$aws_listener" 2>/dev/null || true
	[[ -z $aws_host_dir ]] || rm -rf "$aws_host_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- AWS MCP proxy ---

# The proxy runs here, outside the sandbox, so it can read the host's AWS credentials while the sandbox can't. socat
# starts one proxy for each connection, which is one for each Claude session. Only the socket's folder is mounted.
if [[ -n $MCP_AWS ]]; then
	aws_host_dir="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/claude-rc.XXXXXXXX")"
	# A unix socket path is limited to 108 bytes, including the terminating NUL; socat silently truncates longer ones.
	((${#aws_host_dir} + 9 <= 107)) || die "the AWS MCP socket path under $aws_host_dir is too long; set a shorter XDG_RUNTIME_DIR"
	"$SOCAT" "UNIX-LISTEN:$aws_host_dir/aws.sock,fork,mode=600" "EXEC:$AWS_MCP_LAUNCHER" &
	aws_listener=$!
	for _ in {1..50}; do
		[[ -S $aws_host_dir/aws.sock ]] && break
		kill -0 "$aws_listener" 2>/dev/null || die "the AWS MCP socket listener exited; see the socat error above"
		sleep 0.1
	done
	[[ -S $aws_host_dir/aws.sock ]] || die "the AWS MCP socket did not appear in $aws_host_dir"
	args+=(--bind "$aws_host_dir" "$aws_sandbox_dir")
fi

if [[ -n ${CLAUDE_RC_SHELL:-} ]]; then
	cmd=("$SANDBOX_SH" "$@")
else
	cmd=("$claude" remote-control --no-create-session-in-dir --spawn worktree "$@")
fi

# Arguments go through a file descriptor: closures can exceed ARG_MAX, and it keeps the token off the command line.
rc=0
bwrap --args 3 -- "${cmd[@]}" 3< <(printf '%s\0' "${args[@]}") || rc=$?
exit "$rc"
