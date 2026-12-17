# Lockling

**[actuallyopenmount.space](https://actuallyopenmount.space)**: the actually open OpenMount.

An encrypted drive in Finder, stored in your own Google Drive, Dropbox, Backblaze B2 bucket or Cloudflare R2 bucket. Free and open source (GPL-3.0).

- Files and names are encrypted on your Mac before upload.
- Files take no space until opened, and big files stream.
- Share a file or folder with an expiring link on Google Drive.
- Open your vault on another Mac with your password. Quick search is available with ⌃⌥O.
- Every provider has Recently Deleted: deleted files wait 30 days, kept in your own Drive, Dropbox, B2 or R2 storage. Older versions are Google Drive only.

## Install

Download from [actuallyopenmount.space](https://actuallyopenmount.space), drag it to Applications, then run:

```sh
xattr -dr com.apple.quarantine /Applications/Lockling.app
```

The app isn't notarized yet, so macOS blocks the first open without this. Then turn Lockling on in
**System Settings → General → Login Items & Extensions → File Providers**.

Other storage:

- Dropbox signs in through the browser and uses its own app folder. See
  [Dropbox setup](docs/dropbox-setup.md) for the maintainer configuration.
- Backblaze B2 takes an Application Key you make in Backblaze. See
  [Backblaze B2 setup](docs/backblaze-setup.md).
- Cloudflare R2 uses browser OAuth and a bucket picker. See
  [Cloudflare R2 setup](docs/cloudflare-setup.md) for supported operations and the
  maintainer configuration.

## Build

Needs Xcode, XcodeGen (`brew install xcodegen`) and Go 1.26+.

```sh
cp config/google.env.example config/google.env   # see docs/google-setup.md
scripts/test.sh                                  # engine tests
NATIVE=1 scripts/build-app.sh                    # → build/Lockling.app
```

- `app/`: the Mac app and its Finder extension (SwiftUI, File Provider).
- `engine/`: Go engine (rclone crypt + Google Drive, Dropbox, Backblaze B2 or Cloudflare R2), bundled in the app.
- `site/`: the website and share-link page (Next.js on Cloudflare).

## Limits

- Your storage provider sees the folder structure and encrypted sizes. See [docs/security.md](docs/security.md).
- Opened files sit unencrypted on your Mac like any cloud drive's. Use FileVault.

GPL-3.0, see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
