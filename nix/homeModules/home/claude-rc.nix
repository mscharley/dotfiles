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

    gitlab.host = lib.mkOption {
      type = lib.types.str;
      default = "gitlab.com";
      description = "GitLab instance pushed to over HTTPS and used by the sandboxed GitLab MCP server.";
    };

    gitlab.profile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "full-access";
      description = "`GITLAB_PROFILE` for the sandboxed GitLab MCP server. `null` uses gitlab-mcp's default.";
    };

    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      example = lib.literalExpression "[ pkgs.gitlab-mcp ]";
      description = "Extra packages available inside the sandbox, such as local MCP servers (`gitlab-mcp`).";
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
        gitlabHost = cfg.gitlab.host;
        gitlabProfile = cfg.gitlab.profile;
        inherit (cfg) extraPackages;
      })
    ];
  };
}
