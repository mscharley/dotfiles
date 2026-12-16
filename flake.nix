{
  description = "Nix home-manager module and extra packages";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts/main";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nvf = {
      url = "github:notashelf/nvf/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    claude-rc = {
      url = "gitlab:zantarix/claude-rc";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
  };

  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } (
      { ... }:
      let
        # The claude-rc overlay adds the MCP server packages that the users install on the host.
        overlay = inputs.nixpkgs.lib.composeManyExtensions [
          inputs.claude-rc.overlays.default
          (import ./nix/overlays/default.nix inputs)
        ];
        # The claude-rc flake owns `programs.claude-rc`. ./nix/homeModules/home only sets its defaults.
        homeModule = {
          imports = [
            ./nix/homeModules/home
            inputs.claude-rc.homeManagerModules.default
          ];
        };
      in
      {
        imports = [
          inputs.home-manager.flakeModules.home-manager
        ];

        systems = [
          "x86_64-linux"
          "aarch64-linux"
          "aarch64-darwin"
        ];

        flake =
          { ... }:
          {
            homeModules.home = homeModule;
            homeModules.linux-desktop = ./nix/homeModules/linux-desktop;
            overlays.default = overlay;
          };

        perSystem =
          { system, ... }:
          let
            pkgs = import inputs.nixpkgs {
              inherit system;
              overlays = [ overlay ];
            };
            # Evaluates the home module on its own. Zsh is opt-in, so nothing else type-checks it.
            homeCheck =
              extra:
              (inputs.home-manager.lib.homeManagerConfiguration {
                inherit pkgs;
                modules = [
                  homeModule
                  {
                    home.username = "check";
                    home.homeDirectory = "/home/check";
                    programs.git.settings.user = {
                      name = "Check";
                      email = "check@example.com";
                    };
                  }
                  extra
                ];
              }).activationPackage;
          in
          {
            packages = pkgs.dotfiles;
            checks = {
              home-default = homeCheck { };
              home-zsh = homeCheck { programs.zsh.enable = true; };
            };
          };
      }
    );
}
