cask "systembar" do
  version "2.1.0"
  sha256 "5d8410619b2ba87a73742c2b596d2c809190642a2faa860598cc914fa980249a"

  url "https://github.com/h3nryprod01/systembar/releases/download/v#{version}/SystemBar.zip"
  name "SystemBar"
  desc "Tidy, transparent menu-bar manager — collapse, auto-rescue past the notch, and see every icon"
  homepage "https://pocketdelta.fun/en/apps/systembar/"

  livecheck do
    url :url
    strategy :github_latest
  end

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
