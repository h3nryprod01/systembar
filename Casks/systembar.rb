cask "systembar" do
  version "2.0.3"
  sha256 "4db89143078339bcdd18f013d98041ab9e7afd0531f3dd087bcae5a59b0eed4f"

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
