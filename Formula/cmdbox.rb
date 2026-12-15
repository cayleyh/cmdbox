class Cmdbox < Formula
  desc "Run CLI programs in a macOS Seatbelt sandbox scoped to the current directory"
  homepage "https://localhost/cmdbox"
  url "file://#{File.expand_path("..", __dir__)}", using: :git, branch: "main"
  version "0.1.0"
  head "file://#{File.expand_path("..", __dir__)}", using: :git, branch: "main"

  depends_on :macos

  def install
    bin.install "bin/cmdbox",
                "bin/cmdbox-audit",
                "bin/xnetwork",
                "bin/xclaude",
                "bin/xcodex",
                "bin/xopencode"
    pkgshare.install "profiles"
  end

  test do
    assert_match "(deny default)", shell_output("#{bin}/cmdbox --print-profile")
    assert_match "network : disabled", shell_output("#{bin}/xnetwork --print-profile")
  end
end
