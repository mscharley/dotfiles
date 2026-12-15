# Backported unchanged from nixpkgs PR #563493 (https://github.com/NixOS/nixpkgs/pull/563493), head commit
# 1bc434b7945cdc9aba1bb770a99ea78ad34fa65a, file pkgs/development/python-modules/pydocket/default.nix.
# Delete this folder when the PR reaches the pinned nixpkgs.
{
  lib,
  buildPythonPackage,
  fetchFromGitHub,

  # build-system
  hatch-vcs,
  hatchling,

  # dependencies
  burner-redis,
  cloudpickle,
  cronsim,
  opentelemetry-api,
  opentelemetry-sdk,
  prometheus-client,
  py-key-value-aio,
  python-json-logger,
  redis,
  rich,
  typer,
  typing-extensions,
  uncalled-for,
}:

buildPythonPackage (finalAttrs: {
  pname = "pydocket";
  version = "0.27.2";
  pyproject = true;
  __structuredAttrs = true;

  src = fetchFromGitHub {
    owner = "chrisguidry";
    repo = "docket";
    tag = "python/v${finalAttrs.version}";
    hash = "sha256-0sj9zZqArVTUt/ohFlVcVO0moKU72AG+fsl/Q0eZ00I=";
  };

  # The repository became a uv workspace, with the Python package in `python/`
  sourceRoot = "${finalAttrs.src.name}/python";

  build-system = [
    hatch-vcs
    hatchling
  ];

  pythonRelaxDeps = [
    # The `>=1.45.1` floor only follows upstream's Dependabot lock bumps
    "opentelemetry-api"
  ];
  dependencies = [
    burner-redis
    cloudpickle
    cronsim
    opentelemetry-api
    prometheus-client
    py-key-value-aio
    python-json-logger
    redis
    rich
    typer
    typing-extensions
    uncalled-for
  ]
  ++ py-key-value-aio.optional-dependencies.memory
  ++ py-key-value-aio.optional-dependencies.redis;

  optional-dependencies = {
    metrics = [
      opentelemetry-sdk
    ];
  };

  pythonImportsCheck = [ "docket" ];

  # All tests require internet access
  doCheck = false;

  meta = {
    description = "Distributed background task system for Python";
    homepage = "https://github.com/chrisguidry/docket";
    changelog = "https://github.com/chrisguidry/docket/releases/tag/${finalAttrs.src.tag}";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ GaetanLepage ];
  };
})
