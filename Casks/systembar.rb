cask "systembar" do
  version "2.0.0"
  sha256 "7ab664f80db9f916f9fc23c0783c569b58991d9b604033cd538b8abdb2354d47"

  url "https://github.com/h3nryprod01/systembar/releases/download/v#{version}/SystemBar.zip"
  name "SystemBar"
  desc "Tidy, transparent menu-bar manager — collapse, auto-rescue past the notch, and see every icon"
  homepage "https://pocketdelta.fun/en/apps/systembar/"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "SystemBar.app"

  uninstall quit: "com.systembar.app"

  zap trash: [
    "~/Library/Preferences/com.systembar.app.plist",
    "~/Library/Caches/SystemBar-startup.log",
    "~/Library/Logs/SystemBar",
  ]
end
