{ pkgs }:
pkgs.buildNpmPackage rec {
  pname = "gitlab-mcp";
  version = "14.0.0";

  src = pkgs.runCommand "${pname}-${version}-src" { } ''
    mkdir -p $out
    tar -xzf ${pkgs.fetchurl {
      url = "https://registry.npmjs.org/@structured-world/gitlab-mcp/-/gitlab-mcp-${version}.tgz";
      hash = "sha256-055mJgZRF9nrY/30tmlPIp3A4mX/CS54HxLExStG2CE=";
    }} --strip-components=1 -C $out
    cp ${./package-lock.json} $out/package-lock.json
  '';

  npmDepsHash = "sha256-MCWQBER7J8IUzktnOeyBrntTbrzr3Nrcgo2f3/qduXw=";

  dontNpmBuild = true;

  meta = with pkgs.lib; {
    description = "Advanced GitLab MCP server";
    license = licenses.asl20;
    mainProgram = "gitlab-mcp";
  };
}
