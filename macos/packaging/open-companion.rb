cask "open-companion" do
  version "0.3.1"
  sha256 "c2865a7cadb29b78f635287a5d919eaa695a683becbf4c9aaf2a2a7222b1280e"

  url "https://github.com/sirforce/opencalendarcompanion/releases/download/macos-v#{version}/OpenCompanion-#{version}-macos.zip"
  name "Open Companion"
  desc "Microsoft 365 calendar, meetings, people and mail in the menu bar"
  homepage "https://github.com/sirforce/opencalendarcompanion"

  livecheck do
    url :url
    regex(/^macos-v?(\d+(?:\.\d+)+)$/i)
    strategy :github_latest
  end

  # The app updates itself, so Homebrew leaves upgrades to it unless asked with --greedy.
  auto_updates true
  depends_on macos: :tahoe

  app "OpenCompanion.app"

  zap trash: [
    "~/Library/Application Scripts/io.github.opencalendarcompanion.OpenCompanion",
    "~/Library/Application Scripts/io.github.opencalendarcompanion.OpenCompanion.Widgets",
    "~/Library/Containers/io.github.opencalendarcompanion.OpenCompanion",
    "~/Library/Containers/io.github.opencalendarcompanion.OpenCompanion.Widgets",
    "~/Library/Group Containers/*.io.github.opencalendarcompanion.OpenCompanion",
  ]
end
