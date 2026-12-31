cask "systembar" do
  version "2.0.1"
  sha256 "10b3c490ce51350d26e8dcf2c58d052b6e6675b7072363e1f07ce2627a2f2150"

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
