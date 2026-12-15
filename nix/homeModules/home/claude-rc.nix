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
        inherit (cfg.mcp) github gitlab aws;
        inherit (cfg) extraPackages;
      })
    ];
  };
}
