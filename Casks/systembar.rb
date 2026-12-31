cask "systembar" do
  version "2.0.2"
  sha256 "aa2fdd7903a21b8e5e10e092243225a35a96059db22a6d77945ece3dea83ba74"

  url "https://github.com/h3nryprod01/systembar/releases/download/v#{version}/SystemBar.zip"
  name "SystemBar"
  desc "Tidy, transparent menu-bar manager — collapse, auto-rescue past the notch, and see every icon"
  homepage "https://pocketdelta.fun/en/apps/systembar/"

  depends_on macos: :sonoma
  depends_on arch: :arm64

  app "SystemBar.app"

  uninstall quit: "com.systembar.app"

  zap trash: [
    "~/Library/Preferences/com.systembar.app.plist",
    "~/Library/Caches/SystemBar-startup.log",
    "~/Library/Logs/SystemBar",
  ]
end
