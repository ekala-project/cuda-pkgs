# Package set for CI and the fix-builds skill, mirroring corepkgs' ci/packages.nix.
#
#   nix-build ci/packages.nix -A buildable            # everything that should build
#   nix-build ci/packages.nix -A packages.cudaPackages_13_3.libcublas
#
# `buildable` contains every derivation in every cudaPackages_* scope that is available
# on the current platform (meta.available), so platform-unsupported redistributables are
# skipped rather than failing the build. Eval errors are intentionally not caught.
{
  system ? builtins.currentSystem,
}:
let
  pkgs = import ../. {
    inherit system;
    config.allowUnfree = true;
  };
  inherit (pkgs) lib;

  scopeNames = lib.filter (n: builtins.match "cudaPackages_[0-9_]+" n != null) (lib.attrNames pkgs);

  # `or false` + tryEval: unsupported packages throw from meta checks; don't let that abort eval.
  isBuildable =
    v:
    let
      r = builtins.tryEval (lib.isDerivation v && (v.meta.available or true));
    in
    r.success && r.value;

  packages = lib.genAttrs scopeNames (
    name: lib.recurseIntoAttrs (lib.filterAttrs (_: isBuildable) pkgs.${name})
  );
in
{
  inherit packages;

  buildable = lib.concatMap (
    name: lib.attrValues (removeAttrs packages.${name} [ "recurseForDerivations" ])
  ) scopeNames;
}
