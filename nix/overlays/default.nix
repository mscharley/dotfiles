inputs: final: _: {
  dotfiles = {
    git-extensions = final.callPackage ../packages/git-extensions { };
    gitlab-mcp = final.callPackage ../packages/gitlab-mcp { };
    mcp-proxy-for-aws = final.callPackage ../packages/mcp-proxy-for-aws { };
    neovim =
      (inputs.nvf.lib.neovimConfiguration {
        pkgs = final;
        extraSpecialArgs = {
          pkg-inputs = inputs;
        };
        modules = [ ../packages/neovim ];
      }).neovim;
  }
  // final.lib.optionalAttrs final.stdenv.hostPlatform.isLinux {
    claude-rc = final.callPackage ../packages/claude-rc { };
  };
}
