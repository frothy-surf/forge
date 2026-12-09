# frothy native runner 0.1.3 — generated from each release
# (scripts/public-install-files.sh in the frothy monorepo); do not edit here.
#
#   nix run github:frothy-surf/forge -- run --bundle . --out ./out --hours 24
#   nix profile install github:frothy-surf/forge
#
# The release tarball, prebuilt and self-contained (no nixpkgs needed):
# checked against its NAR hash, used as is.
{
  description = "frothy native runner: forge WRF bundles on Apple Silicon";

  outputs = { self }:
    let
      version = "0.1.3";
      runtime = builtins.fetchTarball {
        url = "https://github.com/frothy-surf/forge/releases/download/native-v0.1.3/frothy-native-0.1.3-aarch64-darwin.tar.xz";
        sha256 = "sha256-49wl3fxbJPKvHzbIv6KYY0N2Cihg/Kwp/45k481BzFY=";
      };
      frothy = derivation {
        name = "frothy-native-${version}";
        inherit version;
        system = "aarch64-darwin";
        builder = "/bin/sh";
        # frothy resolves its runtime root through this link
        args = [ "-c" "/bin/mkdir -p $out/bin && /bin/ln -s ${runtime}/bin/frothy $out/bin/frothy" ];
      };
    in {
      packages.aarch64-darwin = { inherit frothy; default = frothy; };
      apps.aarch64-darwin.default = { type = "app"; program = "${frothy}/bin/frothy"; };
    };
}
