cask "nabiz" do
  # Surum kaynagi: kokteki VERSION. scripts/surum-esitle.sh bu satiri gunceller.
  version "0.19.0"
  # Update with each release: shasum -a 256 Nabiz-mac.zip
  sha256 :no_check

  url "https://github.com/serdarabdulkadir/nabiz/releases/download/v#{version}/Nabiz-mac.zip"
  name "Nabız"
  desc "Menu bar app that shows your Mac and Android phone on each other's screen"
  homepage "https://github.com/serdarabdulkadir/nabiz"

  depends_on macos: ">= :sonoma"

  app "Nabız.app"

  zap trash: [
    "~/Library/Application Support/Nabiz",
    "~/Library/Preferences/com.nabiz.mac.plist",
    "~/Library/Caches/com.nabiz.mac",
    "~/Library/Saved Application State/com.nabiz.mac.savedState",
  ]
end
