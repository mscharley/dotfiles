{ pkgs }:
let
  # mcp-proxy-for-aws 2.x needs fastmcp 4, and the pinned nixpkgs only has fastmcp 3.4.7, which is marked broken
  # against its mcp 2.x. This private package set takes fastmcp 4 and its changed dependencies from nixpkgs PR #563493
  # (https://github.com/NixOS/nixpkgs/pull/563493), in ./fastmcp-backport. Only this package uses the set. When the
  # PR reaches the pinned nixpkgs, delete ./fastmcp-backport and build with pkgs.python3Packages again.
  python = pkgs.python3.override {
    self = python;
    packageOverrides = pyself: _: {
      fastmcp = pyself.callPackage ./fastmcp-backport/fastmcp.nix { };
      fastmcp-slim = pyself.callPackage ./fastmcp-backport/fastmcp-slim.nix { };
      fastmcp-tasks = pyself.callPackage ./fastmcp-backport/fastmcp-tasks.nix { };
      openapi-pydantic = pyself.callPackage ./fastmcp-backport/openapi-pydantic.nix { };
      pydocket = pyself.callPackage ./fastmcp-backport/pydocket.nix { };
      # The C zstd library, not the Python zstd binding that the package set's callPackage would pick.
      pydantic-monty_1 = pyself.callPackage ./fastmcp-backport/pydantic-monty_1.nix { inherit (pkgs) zstd; };
    };
  };
in
python.pkgs.buildPythonApplication (finalAttrs: {
  pname = "mcp-proxy-for-aws";
  version = "2.0.1";
  pyproject = true;

  # https://github.com/aws/mcp-proxy-for-aws
  src = pkgs.fetchPypi {
    pname = "mcp_proxy_for_aws";
    inherit (finalAttrs) version;
    hash = "sha256-1UZArJjfo3mFaSMukKb5eYocb2GXeyY2uSXpweNpxyE=";
  };

  build-system = with python.pkgs; [ hatchling ];

  dependencies = with python.pkgs; [
    fastmcp
    httpx2
    boto3
    botocore
    awscrt
  ];

  pythonImportsCheck = [ "mcp_proxy_for_aws" ];

  meta = {
    description = "Local stdio MCP proxy that signs requests to AWS-hosted MCP servers with SigV4";
    homepage = "https://github.com/aws/mcp-proxy-for-aws";
    license = pkgs.lib.licenses.asl20;
    mainProgram = "mcp-proxy-for-aws";
  };
})
