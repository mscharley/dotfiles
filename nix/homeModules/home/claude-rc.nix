{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.claude-rc;
in
{
  options.dotfiles.claude-rc = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = pkgs.stdenv.hostPlatform.isLinux;
      defaultText = lib.literalExpression "pkgs.stdenv.hostPlatform.isLinux";
      description = "Install `claude-rc`, which runs `claude remote-control` inside a bubblewrap sandbox. Linux only.";
    };

    git.name = lib.mkOption {
      type = lib.types.str;
      default = "Claude";
      description = "Author name for commits made inside the sandbox.";
    };

    git.email = lib.mkOption {
      type = lib.types.str;
      default = "claude@localhost";
      description = "Author email for commits made inside the sandbox.";
    };

    mcp.github = {
      enable = lib.mkEnableOption ''
        the hosted GitHub MCP server, `gh`, and HTTPS pushes to github.com inside the sandbox. `claude-rc` fails to
        start if no `github-token` file exists for the project
      '';

      toolsets = lib.mkOption {
        type = lib.types.nullOr (lib.types.listOf lib.types.str);
        default = null;
        example = [
          "repos"
          "issues"
          "pull_requests"
          "actions"
        ];
        description = ''
          Toolsets for the GitHub MCP server, sent as `X-MCP-Toolsets`. `null` sends no header, so the server uses
          its own default toolsets.
        '';
      };
    };

    mcp.gitlab = {
      enable = lib.mkEnableOption ''
        the local GitLab MCP server, `glab`, and HTTPS pushes to the GitLab host inside the sandbox. `claude-rc`
        fails to start if no `gitlab-token` file exists for the project
      '';

      host = lib.mkOption {
        type = lib.types.str;
        default = "gitlab.com";
        description = "GitLab instance pushed to over HTTPS and used by the GitLab MCP server.";
      };

      profile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "full-access";
        description = "`GITLAB_PROFILE` for the GitLab MCP server. `null` uses gitlab-mcp's default.";
      };

      package = lib.mkPackageOption pkgs [ "dotfiles" "gitlab-mcp" ] { };
    };

    mcp.aws = {
      enable = lib.mkEnableOption ''
        the AWS MCP server. Its SigV4 proxy runs outside the sandbox with the host's AWS credentials, and only a
        socket to it goes into the sandbox, so neither `~/.aws` nor the AWS CLI is visible to the model
      '';

      profiles = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [
          "dev"
          "prod-readonly"
        ];
        description = ''
          AWS profiles the proxy can use. The first one is the default. The others can be selected per tool call
          with the `aws_profile` parameter. An empty list uses `AWS_PROFILE` or the default credential chain.
        '';
      };

      endpoint = lib.mkOption {
        type = lib.types.str;
        default = "https://aws-mcp.us-east-1.api.aws/mcp";
        description = "The SigV4-authenticated MCP endpoint that the proxy connects to.";
      };

      region = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "ap-southeast-2";
        description = "`--region` for the proxy. `null` uses the profile's region or `AWS_REGION`.";
      };

      readOnly = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Pass `--read-only` to the proxy. The proxy then hides every tool that the server does not mark with
          `readOnlyHint`, which includes the tools that run AWS commands against the account (such as `run_script`).
          Only documentation and discovery tools stay. To give read-only account access, leave this off and limit the
          profile's IAM permissions instead.
        '';
      };

      package = lib.mkPackageOption pkgs [ "dotfiles" "mcp-proxy-for-aws" ] { };
    };

    mcp.atlassian = {
      enable = lib.mkEnableOption ''
        the hosted Atlassian (Rovo) MCP server inside the sandbox. An organization admin must allow API token
        authentication for it. `claude-rc` fails to start if no `atlassian-token` file exists for the project
      '';

      email = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "me@example.com";
        description = ''
          `null` sends the `atlassian-token` file as a service account API key (`Bearer`). The key needs the
          `read:me` and `read:account` scopes. Otherwise the file holds a personal API token for this email
          (`Basic`), and activity appears as that person.
        '';
      };

      endpoint = lib.mkOption {
        type = lib.types.str;
        default = "https://mcp.atlassian.com/v2/mcp";
        description = "The URL of the Atlassian MCP server.";
      };
    };

    mcp.circleci = {
      enable = lib.mkEnableOption ''
        the CircleCI CLI and its built-in MCP server (`circleci mcp start`) inside the sandbox. `claude-rc` fails to
        start if no `circleci-token` file exists for the project
      '';

      host = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "https://circleci.example.com";
        description = "`CIRCLE_HOST` for the CircleCI CLI. `null` uses the CLI's default, `https://circleci.com`.";
      };

      package = lib.mkPackageOption pkgs "circleci-cli" { };
    };

    mcp.sonarqube = {
      enable = lib.mkEnableOption ''
        the hosted SonarQube Cloud MCP server inside the sandbox. `claude-rc` fails to start if no `sonarqube-token`
        file exists for the project. The file holds a SonarQube Cloud user token
      '';

      endpoint = lib.mkOption {
        type = lib.types.str;
        default = "https://api.sonarcloud.io/mcp";
        example = "https://api.sonarqube.us/mcp";
        description = ''
          The URL of the SonarQube Cloud MCP server. Organizations in the US region use `https://api.sonarqube.us/mcp`,
          and those in the AU region use `https://api.sonarqube.au/mcp`.
        '';
      };

      organization = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "my-org";
        description = ''
          `SONARQUBE_ORG` for the server. `null` sends no header, and the model must then pass the organization to
          each tool call that needs one.
        '';
      };

      readOnly = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Send `SONARQUBE_READ_ONLY: true`, so the server allows no write operations.";
      };

      toolsets = lib.mkOption {
        type = lib.types.nullOr (lib.types.listOf lib.types.str);
        default = null;
        example = [
          "issues"
          "projects"
          "quality-gates"
        ];
        description = ''
          Toolsets for the server, sent as `SONARQUBE_TOOLSETS`. The list replaces the server's default toolsets, so
          a toolset you omit is not loaded. `null` sends no header and uses the server's default.
        '';
      };
    };

    mcp.newrelic = {
      enable = lib.mkEnableOption ''
        the hosted New Relic MCP server inside the sandbox. An admin must turn on the "API Keys" option of the New
        Relic MCP Server in the feature control manager. `claude-rc` fails to start if no `newrelic-token` file exists
        for the project. The file holds a User API key (`NRAK-...`), which has all of its user's API permissions
      '';

      endpoint = lib.mkOption {
        type = lib.types.str;
        default = "https://mcp.newrelic.com/mcp/";
        example = "https://mcp.eu.newrelic.com/mcp/";
        description = ''
          The URL of the New Relic MCP server. Accounts in the EU region use `https://mcp.eu.newrelic.com/mcp/`, and
          those in the JP region use `https://mcp.jp.newrelic.com/mcp/`.
        '';
      };

      includeTags = lib.mkOption {
        type = lib.types.nullOr (lib.types.listOf lib.types.str);
        default = null;
        example = [
          "discovery"
          "alerting"
        ];
        description = ''
          Tool tags for the server, sent as `include-tags`. Only tools with one of these tags are loaded. `null` sends
          no header and loads every tool.
        '';
      };
    };

    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      example = lib.literalExpression "[ pkgs.jq ]";
      description = ''
        Extra packages available inside the sandbox. Packages needed by an enabled MCP server are added
        automatically.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = pkgs.stdenv.hostPlatform.isLinux;
        message = "dotfiles.claude-rc requires bubblewrap and is only supported on Linux.";
      }
    ];

    home.packages = [
      (pkgs.dotfiles.claude-rc.override {
        gitName = cfg.git.name;
        gitEmail = cfg.git.email;
        inherit (cfg.mcp)
          github
          gitlab
          aws
          atlassian
          circleci
          sonarqube
          newrelic
          ;
        inherit (cfg) extraPackages;
      })
    ];
  };
}
