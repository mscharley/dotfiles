# nixhutch and its `programs.nixhutch` options come from the nixhutch flake, which the flake imports beside this
# module. That module is opt-in; keep the old default here, so nixhutch stays installed on Linux unless turned off.
{
  lib,
  pkgs,
  ...
}:
{
  programs.nixhutch.enable = lib.mkDefault pkgs.stdenv.hostPlatform.isLinux;
  programs.nixhutch.claude.docs.enable = true;
}
