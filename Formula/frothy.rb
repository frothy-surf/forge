# frothy native runner 0.1.2 — generated from each release
# (scripts/public-install-files.sh in the frothy monorepo); do not edit here.
#
#   brew tap frothy-surf/forge https://github.com/frothy-surf/forge
#   brew install frothy-surf/forge/frothy
class Frothy < Formula
  desc "Run forge WRF bundles natively on Apple Silicon (WPS, WRF and frothy)"
  homepage "https://forge.frothy.surf"
  url "https://github.com/frothy-surf/forge/releases/download/native-v0.1.2/frothy-native-0.1.2-aarch64-darwin.tar.xz"
  sha256 "b4cd631fac8f0d76810519ff9d280f52c75bef5c601e2954bfdc2e4ec588dc6a"
  version "0.1.2"
  license :cannot_represent # frothy Run-Only License 1.0; WRF/WPS public domain

  depends_on arch: :arm64
  depends_on macos: :sonoma

  def install
    # the release is a self-contained runtime root (bin, lib, python, tables,
    # wrf_run, worker, VERSION): frothy finds it from its own path
    libexec.install Dir["*"]
    bin.install_symlink libexec/"bin/frothy"
  end

  def caveats
    <<~EOS
      Static data for geogrid, once per Mac:
        frothy geog fetch            # ~29 GB unpacked, or --low-res (~150 MB) to try a setup
      Then, from an exported forge bundle:
        frothy run --bundle . --out ./out --hours 24
    EOS
  end

  test do
    assert_match "frothy native runner", shell_output("#{bin}/frothy version")
  end
end
