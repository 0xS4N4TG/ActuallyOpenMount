# How Sealdrive keeps files private

This page explains the design and, just as important, its limits.

## Keys

| Key | What it is | Where it lives |
|---|---|---|
| **Master key** | 32 random bytes made on your first Mac. Every file key comes from it. | This Mac's login keychain. Never sent anywhere in readable form. |
| **Password** | Chosen by you, at least 12 characters; well-known passwords and simple patterns are refused. | Only in your head. |
| **Recovery key** | 20 random bytes shown as 32 characters in 8 groups of 4 (Crockford base32: no I, L, O or U; `O`→`0`, `I`/`L`→`1` accepted). | Wherever you saved it. Shown once. |

`vault.json` sits in Google Drive's hidden app folder and holds:

- the master key locked with your **password**: Argon2id (3 passes, 256 MiB,
  4 lanes, random 16-byte salt), then AES-256-GCM. The vault ID and the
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
won't open. See weak spot 6 for what isn't detected.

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
   random port on 127.0.0.1. NFS has no real login, so Sealdrive accepts only
   connections from a reserved port (below 1024), which is what macOS's NFS
   client uses. That shuts out ordinary programs that just find the port and
   connect. It is **not** a full barrier: since macOS 10.14 an ordinary
   program can still deliberately bind a reserved port and connect. So
   treat every program you run on this Mac as able to read the drive while
   it's connected, the same as it can read your other files. Eject the drive
   when you don't need it. The lasting fix is to move to Apple's FSKit or
   File Provider, which needs no network listener; that's planned.
4. **This Mac's keychain holds the master key.** Anyone who can use your
   unlocked Mac account can open the drive. Lock your Mac.
5. **Unsigned builds.** The app isn't notarized by Apple. Build it yourself
   from source if you want to be sure what you run.
6. **Swapped or rolled-back files aren't detected.** rclone crypt checks
   each 64 KiB block, but doesn't tie a file's contents to its name, folder
   or version. Someone who controls your Google account could swap two
   files' contents, put back an older version, or delete files, and
   Sealdrive wouldn't notice. A signed list of files is a possible later fix.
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
