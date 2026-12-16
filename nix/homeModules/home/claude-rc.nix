# claude-rc and its `programs.claude-rc` options come from the claude-rc flake, which the flake imports beside this
# module. That module is opt-in; keep the old default here, so claude-rc stays installed on Linux unless turned off.
{
  lib,
  pkgs,
  ...
}:
{
  programs.claude-rc.enable = lib.mkDefault pkgs.stdenv.hostPlatform.isLinux;
}
