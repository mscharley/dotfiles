{
  lib,
  writeShellApplication,
  writeText,
  closureInfo,
  bashInteractive,
  bubblewrap,
  cacert,
  coreutils,
  curl,
  diffutils,
  findutils,
  gawk,
  git,
  gnugrep,
  gnused,
  jq,
  yq-go,
  nix,
  openssh,
  procps,
  ripgrep,
  which,

  # Identity used for commits made inside the sandbox.
  gitName ? "Claude",
  gitEmail ? "claude@localhost",
  # GitLab instance pushed to over HTTPS with the sandbox's group access token.
  gitlabHost ? "gitlab.com",
  # gitlab-mcp tool profile (GITLAB_PROFILE) for the sandboxed MCP server; null uses gitlab-mcp's default.
  gitlabProfile ? null,
  # GitHub MCP toolsets (X-MCP-Toolsets) for the hosted server; null sends no header and uses the server's default.
  githubToolsets ? null,
  # Extra tools made available inside the sandbox, e.g. local MCP servers.
  extraPackages ? [ ],
}:
let
  # Always available inside the sandbox, in addition to whatever the devshell provides.
  baseline = [
    bashInteractive
    coreutils
    which
    curl
    diffutils
    findutils
    gawk
    git
    gnugrep
    gnused
    openssh
    procps
    ripgrep
    yq-go
  ]
  ++ extraPackages;

  # user.signingKey is set at runtime by the wrapper because it depends on $HOME.
  gitconfig = writeText "claude-rc-gitconfig" ''
    [user]
      name = ${gitName}
      email = ${gitEmail}
    [gpg]
      format = ssh
    [commit]
      gpgSign = true
    [tag]
      gpgSign = true
    [init]
      defaultBranch = main
    [url "https://${gitlabHost}/"]
      insteadOf = git@${gitlabHost}:
      insteadOf = ssh://git@${gitlabHost}/
    [credential "https://${gitlabHost}"]
      helper = "!f() { test \"$1\" = get || exit 0; echo username=oauth2; echo \"password=$GITLAB_TOKEN\"; }; f"
    [url "https://github.com/"]
      insteadOf = git@github.com:
      insteadOf = ssh://git@github.com/
    [credential "https://github.com"]
      helper = "!f() { test \"$1\" = get || exit 0; echo username=x-access-token; echo \"password=$GITHUB_TOKEN\"; }; f"
  '';

  closure = closureInfo {
    rootPaths = baseline ++ [
      cacert
      gitconfig
    ];
  };

  runtimeInputs = [
    bubblewrap
    coreutils
    git
    gnugrep
    jq
    nix
    openssh
  ];
in
writeShellApplication {
  name = "claude-rc";

  inherit runtimeInputs;

  text = ''
    # writeShellApplication prepends this to PATH; it is stripped again so it doesn't leak into the sandbox.
    WRAPPER_PATH=${lib.escapeShellArg (lib.makeBinPath runtimeInputs)}
    BASELINE_PATH=${lib.escapeShellArg (lib.makeBinPath baseline)}
    BASELINE_CLOSURE=${closure}/store-paths
    SANDBOX_GITCONFIG=${gitconfig}
    SANDBOX_CACERT=${cacert}/etc/ssl/certs/ca-bundle.crt
    SANDBOX_SH=${bashInteractive}/bin/bash
    SANDBOX_ENV=${coreutils}/bin/env
    GIT_EMAIL=${lib.escapeShellArg gitEmail}
    GITLAB_HOST=${lib.escapeShellArg gitlabHost}
    GITLAB_API_URL=${lib.escapeShellArg "https://${gitlabHost}"}
    GITLAB_PROFILE=${lib.escapeShellArg (if gitlabProfile == null then "" else gitlabProfile)}
    GITHUB_TOOLSETS=${
      lib.escapeShellArg (if githubToolsets == null then "" else lib.concatStringsSep "," githubToolsets)
    }
  ''
  + builtins.readFile ./claude-rc.sh;

  meta = {
    description = "Run claude remote-control inside a bubblewrap sandbox";
    platforms = lib.platforms.linux;
  };
}
