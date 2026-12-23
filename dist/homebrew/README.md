# Homebrew cask

`nabiz.rb` is the cask. A tap repo does not exist yet.

## When the `homebrew-nabiz` repo is created
1. Create the GitHub repo `serdarabdulkadir/homebrew-nabiz` (public).
2. Copy `nabiz.rb` to `Casks/nabiz.rb` in that repo and push.
3. For every release: set `version`, then replace `sha256 :no_check` with the real hash:
   `shasum -a 256 Nabiz-mac.zip`.
4. Check: `brew install --cask serdarabdulkadir/nabiz/nabiz` and `brew audit --cask --online nabiz`.

Notes: the release tag format `v<version>` and the asset name `Nabiz-mac.zip` are assumptions; match them to the real release. The app is ad-hoc signed, not notarized, so Gatekeeper may ask for right-click, Open on first launch.
