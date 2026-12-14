# Lockling

**[actuallyopenmount.space](https://actuallyopenmount.space)**: the actually open OpenMount.

An encrypted drive in Finder, stored in your own Google Drive. Free and open source (GPL-3.0).

- Files and names are encrypted on your Mac before upload. Google only stores noise.
- Files take no space until opened, and big files stream.
- Share a file or folder with a link that expires.
- Recently Deleted, older versions, quick search (⌃⌥O), a second Mac with your password.

## Install

Download from [actuallyopenmount.space](https://actuallyopenmount.space), drag it to Applications, then run:

```sh
xattr -dr com.apple.quarantine /Applications/Lockling.app
```

The app isn't notarized yet, so macOS blocks the first open without this. Then turn Lockling on in
**System Settings → General → Login Items & Extensions → File Providers**.

## Build

Needs Xcode, XcodeGen (`brew install xcodegen`) and Go 1.26+.

```sh
cp config/google.env.example config/google.env   # see docs/google-setup.md
scripts/test.sh                                  # engine tests
NATIVE=1 scripts/build-app.sh                    # → build/Lockling.app
```

- `app/`: the Mac app and its Finder extension (SwiftUI, File Provider).
- `engine/`: Go engine (rclone crypt + Google Drive), bundled in the app.
- `site/`: the website and share-link page (Next.js on Cloudflare).

## Limits

- Google sees your folder structure, not names or contents. See [docs/security.md](docs/security.md).
- Opened files sit unencrypted on your Mac like any cloud drive's. Use FileVault.

GPL-3.0, see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
