# Lockling

_Formerly Sealdrive. Internal names such as the bundle ID, the `sealdrive-engine` binary and the `Sealdrive` folder in Drive keep the old name so existing installs keep working._

**An encrypted drive in Finder, stored in your own Google Drive.** Free and open source (GPL-3.0).

This repository is **ActuallyOpenMount**: a free, open source take on the idea
behind [OpenMount](https://openmount.space/). Lockling has its own name, code,
look and wording; it matches OpenMount's features and flow, not its branding.

- Files are encrypted **on your Mac** before they upload. Google only stores
  scrambled data.
- The drive shows up in Finder. Files take **zero bytes on disk** until you
  open them, and big files **stream**: only the part you use is downloaded.
- Sign in with your own Google account. Storage is your own Google Drive, so
  there's no plan to buy.
- Open the same drive on your other Macs with your password. A recovery key
  gets you back in if you forget it.

## The flow

1. **Sign in with Google** in the app. Lockling asks for app-only access:
   the files it makes itself (`drive.file`) and a hidden app folder
   (`drive.appdata`). It never asks for your whole Drive.
2. **Choose a password.** It locks your key, and the locked copy is kept in
   Drive's hidden app folder so your other Macs can unlock it.
3. **Save your recovery key** (8 groups of 4 characters). It's shown once.
4. **Turn on Lockling in Finder.** macOS asks once, in System Settings, as
   for any cloud drive. The drive then sits under **Locations** in Finder's
   sidebar. Drag files in, open them like any folder.
5. **Every day:** the menu bar shows `N items · X on Mac`, upload progress with
   pause and time left, and a drop target. ⌃⌥O opens quick search from
   anywhere. The window has Drive, Files, Offline, Recently Deleted and
   Settings tabs.
6. **Another Mac:** sign in with the same Google account and type your
   password. Forgot it? Use the recovery key and pick a new password.

## Features

| Feature | Status |
|---|---|
| Encrypted drive in Finder, encrypted names | Built (File Provider location, rclone crypt) |
| Zero bytes on disk until opened | Built (native File Provider placeholders) |
| Streaming of big files | Built (File Provider partial fetching, range reads) |
| Upload in background, pause and resume, time left | Built |
| Drop files on the menu bar icon | Built |
| Recently Deleted, restore for 30 days | Built (Google Drive's bin, also in Finder's Trash) |
| Versions: restore or save a copy | Built (Google Drive revisions) |
| Offline folders ("Kept on this Mac") | Built (the same as Finder's Keep Downloaded) |
| Quick search ⌃⌥O | Built |
| Second Mac with password, recovery key | Built |
| Open at login | Built |
| Share links, file requests | Not planned. Files are encrypted in Drive, so a plain Drive link would give people unreadable data. |

### Differences from OpenMount

| | OpenMount | Lockling |
|---|---|---|
| Storage | Their servers (Backblaze B2) | Your own Google Drive |
| Price | Paid plans | Free |
| Sign-in | Emailed code | Google account |
| Key on a second Mac | iCloud Keychain, or recovery key | Your password (key synced through Drive), or recovery key |
| File cipher | AES-256 | rclone crypt: XSalsa20-Poly1305, names with AES-256 EME |
| Signing | Notarized | Unsigned (ad-hoc), see [docs/install.md](docs/install.md) |

## How it works

```
Finder
  │  File Provider (no kernel extension, no macFUSE, no network volume)
  ▼
SealdriveFileProvider.appex (sandboxed, holds no keys)
  │  /fp API on 127.0.0.1, random token per engine start
  ▼
sealdrive-engine (Go, bundled in the app)
  ├─ item store: stable IDs, change journal for Finder
  ├─ rclone VFS: staging cache, range reads, write-back after 5 s
  ├─ rclone crypt: encrypts names and contents
  ├─ upload gate: pause / resume, progress
  └─ rclone drive backend → My Drive/Sealdrive/data
Lockling.app (Swift, SwiftUI + AppKit)
  └─ menu bar, window, onboarding, keychain, Finder location; talks to
     the engine over the same local API
```

- `engine/` – Go module. `internal/vault` (keys, password and recovery
  locks), `internal/storage` (rclone stack), `internal/fp` (item store and
  the /fp API for the Finder extension), `internal/gate` (upload pause),
  `internal/cloud` (Drive bin, versions, account), `internal/auth` (Google
  sign-in with PKCE), `internal/engine` (control API).
- `app/` – the Mac app and its Finder extension (macOS 13+), built from
  `app/project.yml` with XcodeGen.
- `docs/` – [Google setup](docs/google-setup.md), [install an unsigned
  build](docs/install.md), [security design and limits](docs/security.md).

## Build it

You need a Mac with full Xcode, XcodeGen (`brew install xcodegen`) and Go
1.26 or newer.

```sh
cp config/google.env.example config/google.env   # then fill in, see docs/google-setup.md
scripts/test.sh                                  # engine tests, no Google account needed
scripts/build-app.sh                             # → build/Lockling.app and build/Lockling.dmg
```

`NATIVE=1 scripts/build-app.sh` builds for your Mac's chip only, which is faster.

## What has been tested, and what hasn't

Tested on Linux with the engine's automated tests (`scripts/test.sh`), using a
local folder in place of Google Drive:

- key setup, password unlock on a "second Mac", recovery with a new password,
  wrong password and wrong key rejected, tampered settings rejected;
- files and names are encrypted on the "cloud" side;
- zero bytes cached before a read, a 4 KiB read in the middle of a file
  fetches only part of it, full reads match;
- upload pause holds uploads until resume;
- the control API end to end: list, search, offline pins, delete, disconnect;
- the Finder (/fp) API: stable IDs, paging, change journal, range reads,
  version checks, conflicted copies, rename, move, bin, pins, path lookup;
- swapped, rolled-back and deleted files are refused, a forged or older
  signed list stops the connect, two "Macs" writing at once, crash recovery;
- password scoring (zxcvbn) and the Argon2id cost measurement.

**Not tested yet** (needs a Mac and a real Google account):

- the File Provider rewrite (app and extension) has not been compiled yet;
  expect small fixes on first build;
- real Google sign-in and Drive uploads, the Drive bin and versions;
- the Finder location: turning it on, streaming, Keep Downloaded, saving,
  renaming and conflicts from Finder (the checklist is in
  [docs/file-provider-test.md](docs/file-provider-test.md));
- Open at login for an ad-hoc signed app.

## Files already in your Google Drive

Lockling can't see them, and it doesn't touch them. With app-only access
Google only shows Lockling the files it made itself, and the encrypted drive
lives in its own `Sealdrive` folder.

To encrypt a file you already have in Drive:

1. Download it from Google Drive.
2. Drop it into the Lockling drive in Finder (or on the menu bar icon).
3. Once it has uploaded, delete the plain copy from Google Drive, and empty
   Drive's bin if you want it gone straight away.

A one-click "import from my Drive" would need full Drive access, which is a
restricted scope with a much stricter Google review, so Lockling doesn't do it.

## Known limits

- **Folder structure is visible to Google**, though names aren't. See
  [docs/security.md](docs/security.md).
- **Opened files are kept unencrypted on this Mac**, in the Finder
  location, like any cloud drive's. Sign-out removes them. Use FileVault.
- **Programs running as you can reach the drive while it's connected**,
  as they can in Finder. See [docs/security.md](docs/security.md).
- **Files stay in Lockling's own Finder location.** Only iCloud can keep
  files in place on the Desktop or in Documents.
- **Files changed in Google Drive behind your back are refused.** A signed
  list of your files catches swapped and rolled-back files; a drive made
  before this feature is trusted the first time it connects.
- **Every Mac needs the same Google client.** A build made with another
  Google Cloud project can't see your key or files.
- Google Docs, Sheets and Slides are skipped; Lockling only stores its own
  encrypted files.

## Licence

GPL-3.0, see [LICENSE](LICENSE). Third-party parts are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
