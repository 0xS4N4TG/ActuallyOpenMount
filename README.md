# Sealdrive

**An encrypted drive in Finder, stored in your own Google Drive.** Free and open source (GPL-3.0).

This repository is **ActuallyOpenMount**: a free, open source take on the idea
behind [OpenMount](https://openmount.space/). Sealdrive has its own name, code,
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

1. **Sign in with Google** in the app. Sealdrive asks for app-only access:
   the files it makes itself (`drive.file`) and a hidden app folder
   (`drive.appdata`). It never asks for your whole Drive.
2. **Choose a password.** It locks your key, and the locked copy is kept in
   Drive's hidden app folder so your other Macs can unlock it.
3. **Save your recovery key** (8 groups of 4 characters). It's shown once.
4. **The drive appears in Finder** at `~/Sealdrive`. Drag files in, open them
   like any folder.
5. **Every day:** the menu bar shows `N items · X on Mac`, upload progress with
   pause and time left, and a drop target. ⌃⌥O opens quick search from
   anywhere. The window has Drive, Files, Offline, Recently Deleted and
   Settings tabs.
6. **Another Mac:** sign in with the same Google account and type your
   password. Forgot it? Use the recovery key and pick a new password.

## Features

| Feature | Status |
|---|---|
| Encrypted drive in Finder, encrypted names | Built (rclone crypt) |
| Zero bytes on disk until opened | Built (patched NFS server reports real cached size) |
| Streaming of big files | Built (sparse cache, partial reads) |
| Upload in background, pause and resume, time left | Built |
| Drop files on the menu bar icon | Built |
| Recently Deleted, restore for 30 days | Built (Google Drive's bin) |
| Versions: restore or save a copy | Built (Google Drive revisions) |
| Offline folders ("Kept on this Mac") | Built, best effort (see below) |
| Quick search ⌃⌥O | Built |
| Second Mac with password, recovery key | Built |
| Open at login | Built |
| Share links, file requests | Not planned. Files are encrypted in Drive, so a plain Drive link would give people unreadable data. |

### Differences from OpenMount

| | OpenMount | Sealdrive |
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
  │  NFSv3 on 127.0.0.1 (no kernel extension, no macFUSE)
  ▼
sealdrive-engine (Go, bundled in the app)
  ├─ rclone VFS: full cache, sparse reads, write-back after 5 s
  ├─ rclone crypt: encrypts names and contents
  ├─ upload gate: pause / resume, progress
  └─ rclone drive backend → My Drive/Sealdrive/data
Sealdrive.app (Swift, SwiftUI + AppKit)
  └─ menu bar, window, onboarding, keychain; talks to the engine over a
     local HTTP API protected by a random token
```

- `engine/` – Go module. `internal/vault` (keys, password and recovery
  locks), `internal/storage` (rclone stack), `internal/mount` (NFS server and
  `mount_nfs`), `internal/gate` (upload pause), `internal/cloud` (Drive bin,
  versions, account), `internal/auth` (Google sign-in with PKCE),
  `internal/engine` (control API).
- `app/` – Swift package for the Mac app (macOS 13+).
- `docs/` – [Google setup](docs/google-setup.md), [install an unsigned
  build](docs/install.md), [security design and limits](docs/security.md).

## Build it

You need a Mac with Xcode (or its command line tools) and Go 1.26 or newer.

```sh
cp config/google.env.example config/google.env   # then fill in, see docs/google-setup.md
scripts/test.sh                                  # engine tests, no Google account needed
scripts/build-app.sh                             # → build/Sealdrive.app and build/Sealdrive.dmg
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
- the control API end to end: list, search, offline pins, delete, eject;
- swapped, rolled-back and deleted files are refused, a forged or older
  signed list stops the connect, two "Macs" writing at once, crash recovery;
- password scoring (zxcvbn) and the Argon2id cost measurement;
- the NFS peer check, against a real connection held by another process.

**Not tested yet** (needs a Mac and a real Google account):

- the Swift app has not been compiled; expect small fixes on first build;
- real Google sign-in and Drive uploads, the Drive bin and versions;
- the Finder mount on macOS: mounting into `~/Sealdrive` as a normal user,
  how Finder shows it in the sidebar, Get Info showing "Zero bytes on disk";
- Open at login for an ad-hoc signed app;
- on macOS, that `lsof` finds no program behind the kernel's NFS connection
  (if the mount is refused, set `SEALDRIVE_NFS_NO_PEER_CHECK=1` for the
  engine and report it).

## Files already in your Google Drive

Sealdrive can't see them, and it doesn't touch them. With app-only access
Google only shows Sealdrive the files it made itself, and the encrypted drive
lives in its own `Sealdrive` folder.

To encrypt a file you already have in Drive:

1. Download it from Google Drive.
2. Drop it into the Sealdrive drive in Finder (or on the menu bar icon).
3. Once it has uploaded, delete the plain copy from Google Drive, and empty
   Drive's bin if you want it gone straight away.

A one-click "import from my Drive" would need full Drive access, which is a
restricted scope with a much stricter Google review, so Sealdrive doesn't do it.

## Known limits

- **Offline folders** are kept by reading pinned files into the cache and
  re-checking every 20 minutes. If the cache size limit is reached, pinned
  files can still be cleared. Raise the limit in Settings if you pin a lot.
- **Folder structure is visible to Google**, though names aren't. See
  [docs/security.md](docs/security.md).
- **Opened files are cached unencrypted** under `~/Library/Caches/Sealdrive`.
  They're kept out of backups and deleted on sign-out. Use FileVault.
- **Other programs on your Mac can reach the drive while it's connected.**
  The Finder link is a local NFS server. Sealdrive only accepts the Mac's own
  NFS client (a reserved port, and no program of yours holding the
  connection), but a program run by another account or an admin can get past
  that. See [docs/security.md](docs/security.md).
- **Files changed in Google Drive behind your back are refused.** A signed
  list of your files catches swapped and rolled-back files; a drive made
  before this feature is trusted the first time it connects.
- **Every Mac needs the same Google client.** A build made with another
  Google Cloud project can't see your key or files.
- Google Docs, Sheets and Slides are skipped; Sealdrive only stores its own
  encrypted files.

## Licence

GPL-3.0, see [LICENSE](LICENSE). Third-party parts are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
