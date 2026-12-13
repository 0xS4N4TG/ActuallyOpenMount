# How Sealdrive keeps files private

This page explains the design and, just as important, its limits.

## Keys

| Key | What it is | Where it lives |
|---|---|---|
| **Master key** | 32 random bytes made on your first Mac. Every file key comes from it. | This Mac's login keychain (this device only). Never sent anywhere in readable form. |
| **Password** | Chosen by you, at least 10 characters. | Only in your head. |
| **Recovery key** | 20 random bytes shown as 32 characters in 8 groups of 4 (Crockford base32: no I, L, O or U; `O`→`0`, `I`/`L`→`1` accepted). | Wherever you saved it. Shown once. |

`vault.json` sits in Google Drive's hidden app folder and holds:

- the master key locked with your **password**: Argon2id (3 passes, 256 MiB,
  4 lanes, random 16-byte salt), then AES-256-GCM. The KDF settings and the
  vault ID are bound into the GCM additional data, so they can't be swapped;
- the master key locked with your **recovery key**: HKDF-SHA256 (salted with
  your Google account's Drive ID) then AES-256-GCM;
- a 16-byte key check, so a wrong key is caught before anything is mounted.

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
files, but can't read them. A changed file fails its check and won't open.

## The weak spots, plainly

1. **Your password is the gate for new Macs.** `vault.json` sits in your
   Google Drive. Someone with access to your Google account can copy it and
   try to guess the password offline. Argon2id with 256 MiB makes each guess
   slow, but a short or reused password can still fall. Use a long passphrase.
2. **Opened files are cached unencrypted on this Mac** in
   `~/Library/Caches/Sealdrive/`. That's how streaming and "kept on this Mac"
   work. Turn on **FileVault** so the disk itself is encrypted.
3. **This Mac's keychain holds the master key.** Anyone who can use your
   unlocked Mac account can open the drive. Lock your Mac.
4. **Unsigned builds.** The app isn't notarized by Apple. Build it yourself
   from source if you want to be sure what you run.
5. **No independent audit.** The code is open for review; it hasn't had a
   professional one yet.

## Getting your files out without the app

Because the format is plain rclone crypt, you can read your files with stock
rclone. The engine derives the rclone password and salt as
`base64url(HKDF-SHA256(masterKey, info))` with the info strings
`sealdrive rclone password v1` and `sealdrive rclone salt v1`; see
`engine/internal/vault`. A small export command is on the roadmap.

## Reporting a problem

Please report security issues privately to the repository owner rather than
in a public issue.
