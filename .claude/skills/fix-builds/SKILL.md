---
name: fix-builds
description: Fix all broken builds in cuda-pkgs (typically after bumping the corepkgs pin). Runs a keep-going build of ci/packages.nix in the background while iterating on failures in the foreground until every cudaPackages_* scope builds.
---

# Fixing cuda-pkgs builds

Adapted from corepkgs' `.agents/skills/fix-builds`. The package set to build is
[`ci/packages.nix`](../../../ci/packages.nix):

- `buildable` — every derivation in every `cudaPackages_*` scope that is
  `meta.available` on the current system (unfree is allowed).
- `packages.<scope>.<attr>` — a single package, e.g.
  `packages.cudaPackages_13_3.libcublas`.

## Platform constraints

- Builds only run on **x86_64-linux** (local machine and the remote builder are
  x86_64; there is no binfmt).
- **aarch64-linux is eval-only**:
  `nix-instantiate --system aarch64-linux ci/packages.nix -A buildable`.
- After a corepkgs bump expect a full stdenv bootstrap rebuild (hundreds of
  drvs, several gcc versions). nccl is a slow source build.

## Procedure

### 1. Evaluate first

```bash
nix-instantiate ci/packages.nix -A buildable | wc -l
nix-instantiate --system aarch64-linux ci/packages.nix -A buildable | wc -l
```

Compare counts against the previous pin. A large **drop** means packages became
"unavailable" (usually a meta-check failure: `meta.available` turns false and
`ci/packages.nix` silently filters them out). Check one directly:

```bash
nix-instantiate --arg config '{ allowUnfree = true; }' -A cudaPackages.libcublas
```

`maintainers/eval-sweep.sh` (if present) evaluates every attribute individually
and reports FAIL/SKIP.

### 2. Launch the background build

With `run_in_background: true`:

```bash
nix-build ci/packages.nix -A buildable --keep-going --max-jobs 5 --no-out-link > /tmp/cuda-build.log 2>&1
```

Don't wait on it; it warms the store.

### 3. Foreground fix loop

```bash
nix-build ci/packages.nix -A buildable --max-jobs 1 --no-out-link 2>&1 | tail -40
```

Stops at the first failure. For each failure:

1. Find the failing drv and read `nix log /nix/store/…drv`.
2. Classify it (below), read the expression, fix it.
3. Validate the single package: `nix-build ci/packages.nix -A packages.<scope>.<attr>`
   for every scope that contains it, plus the aarch64 eval.
4. `nix fmt <files>` and commit (one commit per fix).
5. Re-run the loop until it exits 0.

## Known failure patterns (corepkgs drift)

| Symptom | Cause | Fix |
|---|---|---|
| `invalid meta attrset` / `meta.maintainers` unrecognized; `buildable` shrinks | corepkgs removed `meta.maintainers` and `meta.teams` | Delete `maintainers`/`teams` from `meta` |
| `called with unexpected argument 'useCcForLibs'` | `gccNStdenv.cc` is a gcc-releases variant (`mkManyVariants`); its `.override` is the variant builder, not cc-wrapper | Re-wrap: `overrideCC s (buildPackages.wrapCC s.cc.cc)` before `stdenvAdapters.useLibsFrom` (see `cuda/backend-stdenv/default.nix`) |
| pre/post hooks run twice (e.g. `moveToOutput` twice, duplicate files) | corepkgs `runPhase` runs `preX`/`postX` itself | Drop explicit `runHook preX` / `runHook postX` from custom phases |
| `<a> <b>: invalid variable name` in `multiple-outputs.sh` | corepkgs iterates `propagatedBuildOutputs` as an array (always `__structuredAttrs`) | Never flatten it to a string in hooks; loop with `"${propagatedBuildOutputs[@]}"` |
| `srcOnly` output contains build outputs | corepkgs `srcOnly` differs from nixpkgs | Use a small `mkDerivation` that unpacks/patches only |
| `-Werror=…` | newer default gcc | `env.NIX_CFLAGS_COMPILE = "-Wno-error=<warning>";` — never blanket `-w` |
| `nvcc` rejects host compiler / `unsupported GNU version` | default gcc newer than `cuda/db` NVCC compatibility | Check `nvccCompatibilities` in `cuda/db/`; backendStdenv should pick an older `gccNStdenv` |
| `Build failed due to failed dependency` | a dependency failed first | Fix the leaf first; if it lives in corepkgs, report/fix upstream and note it |
| `attribute '<name>' missing` | corepkgs renamed/removed an attr | Find the replacement in `$(nix eval --impure --raw --expr '(import ./pins.nix).core.outPath')` |
| autoPatchelf `could not satisfy dependency` | redist package needs a new lib | Add to `buildInputs` in `cuda/pkgs/<pkg>.nix` (or `autoPatchelfIgnoreMissingDeps` for driver libs like `libcuda.so.1`) |

`builtins.tryEval` cannot catch missing-attribute errors, so those abort eval of
`ci/packages.nix` entirely — fix them first.

## Locating sources

- Redist packages: `cuda/pkgs/<name>.nix` (attribute `foo_bar` ↔ file `foo-bar.nix`) or `cuda/pkgs/<name>/package.nix`.
- Shared redist builder: `cuda/build-redist/default.nix`.
- Compiler selection: `cuda/backend-stdenv/default.nix`.
- Cross-scope overrides/aliases: `cuda-packages.nix`.
- Anything outside `cuda/` comes from corepkgs (`pins.nix`).

## Commits

One commit per fix:

- `pins: update corepkgs` — the pin bump itself
- `cudaPackages.<pname>: fix build`
- `cudaPackages: <description>` — for shared infrastructure (build-redist, backendStdenv)
