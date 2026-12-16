{
  lib,
  writeShellApplication,
  writeShellScript,
  writeText,
  closureInfo,
  bashInteractive,
  bubblewrap,
  cacert,
  circleci-cli,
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
  # The hosted Atlassian (Rovo) MCP server. Needs an atlassian-token file when enabled.
  #   email: null sends the token as a service account API key (Bearer); otherwise the token is a personal API token
  #   for this email (Basic). endpoint: the MCP URL.
  atlassian ? { },
  # The CircleCI CLI and its built-in MCP server (`circleci mcp start`). Needs a circleci-token file when enabled.
  #   host: CIRCLE_HOST (null uses the CLI's default); package: the CircleCI CLI.
  circleci ? { },
  # The hosted SonarQube Cloud MCP server. Needs a sonarqube-token file when enabled.
  #   endpoint: the MCP URL; organization: SONARQUBE_ORG (null sends no header); readOnly; toolsets: SONARQUBE_TOOLSETS
  #   (null sends no header).
  sonarqube ? { },
  # The hosted New Relic MCP server. Needs a newrelic-token file (a User API key) when enabled.
  #   endpoint: the MCP URL; includeTags: include-tags (null sends no header).
  newrelic ? { },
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
  atlassianCfg = {
    enable = false;
    email = null;
    endpoint = "https://mcp.atlassian.com/v2/mcp";
  }
  // atlassian;
  circleciCfg = {
    enable = false;
    host = null;
    package = circleci-cli;
  }
  // circleci;
  sonarqubeCfg = {
    enable = false;
    endpoint = "https://api.sonarcloud.io/mcp";
    organization = null;
    readOnly = false;
    toolsets = null;
  }
  // sonarqube;
  newrelicCfg = {
    enable = false;
    endpoint = "https://mcp.newrelic.com/mcp/";
    includeTags = null;
  }
  // newrelic;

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
  ++ lib.optional circleciCfg.enable circleciCfg.package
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
    MCP_ATLASSIAN=${flag atlassianCfg.enable}
    MCP_CIRCLECI=${flag circleciCfg.enable}
    MCP_SONARQUBE=${flag sonarqubeCfg.enable}
    MCP_NEWRELIC=${flag newrelicCfg.enable}
    GITLAB_HOST=${lib.escapeShellArg gitlabCfg.host}
    GITLAB_API_URL=${lib.escapeShellArg "https://${gitlabCfg.host}"}
    GITLAB_PROFILE=${lib.escapeShellArg (if gitlabCfg.profile == null then "" else gitlabCfg.profile)}
    GITHUB_TOOLSETS=${
      lib.escapeShellArg (
        if githubCfg.toolsets == null then "" else lib.concatStringsSep "," githubCfg.toolsets
      )
    }
    ATLASSIAN_EMAIL=${
      lib.escapeShellArg (if atlassianCfg.email == null then "" else atlassianCfg.email)
    }
    ATLASSIAN_MCP_URL=${lib.escapeShellArg atlassianCfg.endpoint}
    CIRCLECI_HOST=${lib.escapeShellArg (if circleciCfg.host == null then "" else circleciCfg.host)}
    SONARQUBE_MCP_URL=${lib.escapeShellArg sonarqubeCfg.endpoint}
    SONARQUBE_ORG=${
      lib.escapeShellArg (if sonarqubeCfg.organization == null then "" else sonarqubeCfg.organization)
    }
    SONARQUBE_READ_ONLY=${flag sonarqubeCfg.readOnly}
    SONARQUBE_TOOLSETS=${
      lib.escapeShellArg (
        if sonarqubeCfg.toolsets == null then "" else lib.concatStringsSep "," sonarqubeCfg.toolsets
      )
    }
    NEWRELIC_MCP_URL=${lib.escapeShellArg newrelicCfg.endpoint}
    NEWRELIC_INCLUDE_TAGS=${
      lib.escapeShellArg (
        if newrelicCfg.includeTags == null then "" else lib.concatStringsSep "," newrelicCfg.includeTags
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
