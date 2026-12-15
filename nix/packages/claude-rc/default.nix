{
  lib,
  writeShellApplication,
  writeShellScript,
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
  gh,
  git,
  glab,
  gnugrep,
  gnused,
  jq,
  yq-go,
  nix,
  openssh,
  procps,
  ripgrep,
  socat,
  which,

  # Identity used for commits made inside the sandbox.
  gitName ? "Claude",
  gitEmail ? "claude@localhost",
  # The hosted GitHub MCP server, gh and HTTPS pushes to github.com. Needs a github-token file when enabled.
  #   toolsets: X-MCP-Toolsets for the server; null sends no header and uses the server's default.
  github ? { },
  # The local GitLab MCP server, glab and HTTPS pushes to the GitLab host. Needs a gitlab-token file when enabled.
  #   host: GitLab instance; profile: GITLAB_PROFILE (null uses gitlab-mcp's default); package: the gitlab-mcp server.
  gitlab ? { },
  # The AWS MCP server, through mcp-proxy-for-aws running outside the sandbox with the host's AWS credentials.
  #   profiles, endpoint, region (null for the default), readOnly; package: mcp-proxy-for-aws.
  aws ? { },
  # Extra tools made available inside the sandbox.
  extraPackages ? [ ],
}:
let
  githubCfg = {
    enable = false;
    toolsets = null;
  }
  // github;
  gitlabCfg = {
    enable = false;
    host = "gitlab.com";
    profile = null;
    package = null;
  }
  // gitlab;
  awsCfg = {
    enable = false;
    profiles = [ ];
    endpoint = "https://aws-mcp.us-east-1.api.aws/mcp";
    region = null;
    readOnly = false;
    package = null;
  }
  // aws;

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
  ++ lib.optional githubCfg.enable gh
  ++ lib.optionals gitlabCfg.enable [
    glab
    gitlabCfg.package
  ]
  # Only the client end of the AWS socket; the proxy itself stays outside the sandbox.
  ++ lib.optional awsCfg.enable socat
  ++ extraPackages;

  # user.signingKey is set at runtime by the wrapper because it depends on $HOME.
  gitconfig = writeText "claude-rc-gitconfig" (
    ''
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
    ''
    + lib.optionalString gitlabCfg.enable ''
      [url "https://${gitlabCfg.host}/"]
        insteadOf = git@${gitlabCfg.host}:
        insteadOf = ssh://git@${gitlabCfg.host}/
      [credential "https://${gitlabCfg.host}"]
        helper = "!f() { test \"$1\" = get || exit 0; echo username=oauth2; echo \"password=$GITLAB_TOKEN\"; }; f"
    ''
    + lib.optionalString githubCfg.enable ''
      [url "https://github.com/"]
        insteadOf = git@github.com:
        insteadOf = ssh://git@github.com/
      [credential "https://github.com"]
        helper = "!f() { test \"$1\" = get || exit 0; echo username=x-access-token; echo \"password=$GITHUB_TOKEN\"; }; f"
    ''
  );

  # Runs on the host, outside the sandbox, once for each connection to the AWS socket. Not part of the sandbox
  # closure, so the proxy, boto3 and the host's AWS credentials stay out of reach of the model.
  awsLauncher = writeShellScript "claude-rc-aws-mcp" ''
    exec ${lib.getExe awsCfg.package} ${
      lib.escapeShellArgs (
        [ awsCfg.endpoint ]
        ++ lib.optionals (awsCfg.profiles != [ ]) ([ "--profile" ] ++ awsCfg.profiles)
        ++ lib.optionals (awsCfg.region != null) [
          "--region"
          awsCfg.region
        ]
        ++ lib.optional awsCfg.readOnly "--read-only"
      )
    }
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

  flag = enabled: lib.escapeShellArg (if enabled then "1" else "");
in
assert lib.assertMsg (
  !gitlabCfg.enable || gitlabCfg.package != null
) "claude-rc: gitlab.package must be set when the GitLab MCP is enabled";
assert lib.assertMsg (
  !awsCfg.enable || awsCfg.package != null
) "claude-rc: aws.package must be set when the AWS MCP is enabled";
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
    MCP_GITHUB=${flag githubCfg.enable}
    MCP_GITLAB=${flag gitlabCfg.enable}
    MCP_AWS=${flag awsCfg.enable}
    GITLAB_HOST=${lib.escapeShellArg gitlabCfg.host}
    GITLAB_API_URL=${lib.escapeShellArg "https://${gitlabCfg.host}"}
    GITLAB_PROFILE=${lib.escapeShellArg (if gitlabCfg.profile == null then "" else gitlabCfg.profile)}
    GITHUB_TOOLSETS=${
      lib.escapeShellArg (
        if githubCfg.toolsets == null then "" else lib.concatStringsSep "," githubCfg.toolsets
      )
    }
    AWS_MCP_LAUNCHER=${if awsCfg.enable then awsLauncher else "''"}
    SOCAT=${socat}/bin/socat
  ''
  + builtins.readFile ./claude-rc.sh;

  meta = {
    description = "Run claude remote-control inside a bubblewrap sandbox";
    platforms = lib.platforms.linux;
  };
}
