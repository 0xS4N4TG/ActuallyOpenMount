# How Sealdrive keeps files private

This page explains the design and, just as important, its limits.

## Keys

| Key | What it is | Where it lives |
|---|---|---|
| **Master key** | 32 random bytes made on your first Mac. Every file key comes from it. | This Mac's login keychain. Never sent anywhere in readable form. |
| **Password** | Chosen by you, at least 12 characters, and scored with [zxcvbn](https://github.com/trustelem/zxcvbn): it must need an estimated 10¹⁰ guesses or more (zxcvbn score 4). Your Google name and email, and words like "sealdrive", "google" and "drive", count as known to an attacker. | Only in your head. |
| **Recovery key** | 20 random bytes shown as 32 characters in 8 groups of 4 (Crockford base32: no I, L, O or U; `O`→`0`, `I`/`L`→`1` accepted). | Wherever you saved it. Shown once. |

`vault.json` sits in Google Drive's hidden app folder and holds:

- the master key locked with your **password**: Argon2id (random 16-byte
  salt, 4 lanes), then AES-256-GCM. The cost is measured on the Mac where you
  set the password: it uses 512 MiB if one pass there takes a quarter of a
  second or less (otherwise 256 MiB), then adds passes until unlocking takes
  about a second, between 3 and 8 passes. It never goes below 3 passes at
  256 MiB. The vault ID and the
  memory setting are bound into the GCM additional data; changing any other
  setting changes the derived key, so the lock simply fails to open. Settings
  read from Drive are capped (at most 10 passes, 2 GiB, 16 lanes) so a
  damaged or crafted file can't hang the app;
- the master key locked with your **recovery key**: HKDF-SHA256 (salted with
  your Google account's Drive ID) then AES-256-GCM;
- a 16-byte key check, so a wrong key is caught before anything is mounted.

Next to the encrypted data, `Sealdrive/sealdrive.json` holds the vault ID and
nothing secret. If `vault.json` goes missing or is replaced, the app notices
that it doesn't match the files and stops, instead of making a new key over
existing files.

**Changing your password or recovery key** writes a new `vault.json` and
deletes the earlier versions Google Drive keeps of it, so the old password
and old recovery key stop working. The master key itself stays the same: if
you think the master key itself leaked, changing the password doesn't help.
That needs a full re-encrypt, which isn't built yet.

On a new Mac you sign in with Google, the app reads `vault.json`, and your
password unlocks the master key. Forgot the password? The recovery key
unlocks it and you set a new password. Lose both and nobody can open your
files, including the author of this app.

## Files

Files are encrypted with [rclone's crypt format](https://rclone.org/crypt/),
unchanged, so any copy of rclone can read your files in an emergency (see
"Getting your files out" below):

- **Contents:** NaCl secretbox (XSalsa20-Poly1305) in 64 KiB blocks, each
  file with its own random nonce. Each block is authenticated, so a changed
  byte is detected.
- **Names:** file and folder names are encrypted with EME (AES-256), then
  base32. The rclone password and salt are derived from the master key with
  HKDF-SHA256.

OpenMount says it uses AES-256. Sealdrive keeps rclone's tested format instead
of inventing a new one. XSalsa20-Poly1305 is a modern authenticated cipher
with a 256-bit key; the difference doesn't make your files weaker.

## What Google can and can't see

Google **can't** see: file contents, file names, folder names.

Google **can** see:

- how many files and folders you have and how they're nested;
- each file's size, rounded up a little;
- when files are added or changed;
- that you use Sealdrive (the folder is called `Sealdrive`).

Anyone who controls your Google account can delete or corrupt your encrypted
files, but can't read them. A changed block inside a file fails its check and
won't open.

## Swapped, rolled-back and deleted files

rclone crypt checks each 64 KiB block, but on its own doesn't tie a file's
contents to its name or version. So Sealdrive keeps a **signed list of your
files** (the manifest) in Google Drive's hidden app folder:

- Every encrypted file starts with a 24-byte random nonce, and every block
  of the file is bound to it. The manifest records each file's nonce and
  size under its encrypted path. When a file is opened, Sealdrive checks the
  nonce before handing over any data. A file swapped with another, or put
  back to an older version, has a different nonce and is refused.
- The manifest is split into 16 parts named by their SHA-256, plus an index
  signed with HMAC-SHA256 under a key derived from the master key. Google
  can't make a valid index without your key.
- Each index has a sequence number. Every Mac remembers the highest one it
  has seen (in `~/Library/Application Support/Sealdrive/`), so an older
  index put back in Drive is refused, and the drive stays ejected.
- Moves, renames, deletes and restores from Recently Deleted update the
  list. Two Macs writing at the same time merge their changes.
- After connecting, Sealdrive compares the list with what is in Drive and
  shows files that were changed, added or deleted outside Sealdrive in the
  Drive tab. **Trust Current Files…** starts a new list from what is there
  now, for when you changed the files yourself.

Limits:

- A drive made before this feature is trusted as it is the first time it is
  connected (trust on first use). The same applies to a file the list
  doesn't know yet while that first scan runs.
- A Mac that has never connected has no "highest number" yet, so on that
  Mac a rolled-back list isn't caught on the very first connect.
- If two Macs save the list at the same instant, one can briefly miss the
  other's last change; it is written again on the next save.
- Someone who controls your Google account can still delete files. That is
  detected and shown, but can't be undone by Sealdrive.

## The weak spots, plainly

1. **Your password is the gate for new Macs.** `vault.json` sits in your
   Google Drive. Someone with access to your Google account can copy it and
   try to guess the password offline. Argon2id with 256 MiB makes each guess
   slow, but a short or reused password can still fall. Use a long passphrase.
2. **Opened files are cached unencrypted on this Mac** in
   `~/Library/Caches/Sealdrive/`. That's how streaming and "kept on this Mac"
   work. The folder is left out of Time Machine and similar backups, and
   **Sign Out** deletes it (after uploads finish). **Settings → Drive → Remove
   Downloaded Copies** deletes it at any time. Turn on **FileVault** so
   the disk itself is encrypted.
3. **The Finder link is a local NFS server.** While the drive is connected,
   the engine serves the decrypted files to the Mac's own NFS client on a
   random port on 127.0.0.1. NFS has no real login, so Sealdrive checks
   every connection twice:
   - it must come from a reserved port (below 1024), as macOS's NFS client
     does. That shuts out programs that just find the port and connect;
   - since macOS 10.14 any program can bind a reserved port, so Sealdrive
     also asks `lsof` which programs hold the other end. The Mac's NFS
     client is part of the kernel and belongs to no program. If any of your
     programs holds it, the connection is refused, except Apple's
     `/sbin/mount_nfs` while Sealdrive itself is mounting the drive.

   What remains: `lsof` without admin rights only sees your own programs,
   so a program run by **another account** on this Mac, or by an admin, is
   not caught by the second check. The drive's files are 0700/0600 so other
   accounts can't read them through Finder. A program running as you can
   already read the drive at its folder (macOS asks before an app reads a
   network volume), so the check stops it from going around that prompt.
   If `lsof` can't run, only the reserved-port check applies, and the
   engine log says so. Eject the drive when you don't need it.

   Apple's FSKit and File Provider avoid the network listener entirely, but
   both need entitlements that only a paid Apple Developer account can sign:
   FSKit needs `com.apple.developer.fskit.fsmodule`, which a free account's
   profile can't carry, and a File Provider extension needs an App Group,
   which macOS 15 ties to a Team ID that ad-hoc signed apps don't have.
   So an unsigned build stays on NFS.
4. **This Mac's keychain holds the master key.** Anyone who can use your
   unlocked Mac account can open the drive. Lock your Mac.
5. **Unsigned builds.** The app isn't notarized by Apple. Build it yourself
   from source if you want to be sure what you run.
6. **Swaps and rollbacks are caught, with limits.** See "Swapped,
   rolled-back and deleted files" above for the first-connect cases it
   can't cover.
7. **Secrets in memory.** The master key, password and Google token pass
   through the engine as ordinary Go strings and JSON, which Go can't
   reliably wipe. Anything that can read the engine's memory can read them.
8. **The engine log** (`~/Library/Logs/Sealdrive/engine.log`, readable only
   by you) can contain decrypted file names.
9. **No independent audit.** The code is open for review; it hasn't had a
   professional one yet. An AI-assisted review was done and its findings
   fixed or listed here.

## Getting your files out without the app

Because the format is plain rclone crypt, you can read your files with stock
rclone. The engine derives the rclone password and salt as
`base64url(HKDF-SHA256(masterKey, info))` with the info strings
`sealdrive rclone password v1` and `sealdrive rclone salt v1`; see
`engine/internal/vault`. A small export command is on the roadmap.

## Reporting a problem

Please report security issues privately to the repository owner rather than
in a public issue.
