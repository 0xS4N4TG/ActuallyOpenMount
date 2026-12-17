# Backblaze B2 setup

Lockling can keep a vault in a private Backblaze B2 bucket. B2 has no
sign-in page for apps, so you make an **Application Key** in Backblaze and
paste it into Lockling. This needs no build setup: **Connect Backblaze B2**
is in every build.

## Make a bucket and a key

1. In Backblaze, open **B2 Cloud Storage → Buckets → Create a Bucket**. Name it
   (for example `lockling-vault-1234`; bucket names are unique across
   Backblaze). Set **Files in Bucket are: Private**. Leave **Object Lock** off:
   it would stop Lockling deleting files.
2. Open **Application Keys → Add a New Application Key**.
   - **Allow access to Bucket(s)**: pick that bucket. A key limited to one
     bucket cannot touch anything else in your account.
   - **Type of Access**: Read and Write.
   - **File name prefix**: leave it empty (or `Sealdrive/`).
   - Click **Create New Key**. Backblaze shows the **keyID** and the
     **applicationKey** once. Copy both now.
3. In Lockling choose **Connect Backblaze B2**, paste the Key ID and the
   Application Key, and click **Check Key**. Lockling asks Backblaze whether the key
   works and has the permissions it needs, then you choose the bucket
   (filled in for you when the key is limited to one) and click **Connect Bucket**.

The key needs these capabilities, which Read and Write gives it:
`listFiles`, `readFiles`, `writeFiles` and `deleteFiles`. If one is missing,
Lockling says which. A key for the whole account also works, but it can reach
every bucket, so Lockling suggests a key limited to one bucket.

Lockling keeps the Key ID, the Application Key and the bucket name in the
macOS login Keychain. They never go to a file, a log or a URL, and the engine
sends them only to Backblaze. To stop Lockling using the key, delete it in
Backblaze, or sign out in Lockling's settings and then delete the key.

Use the same bucket on your other Macs (with a key for it) to reopen the
vault with your Lockling password or recovery key. Each provider has its own
vault. Signing out and connecting another provider does not migrate any data.

## Where files go

Encrypted files sit in `Sealdrive/data/` in the bucket and the sealed key and
signed file list in `Sealdrive/.appdata/`. Names are encrypted. A folder
that is empty is kept with a small empty file called `.lockling-dir` inside it,
because B2 only has file names, not folders.

## Deleting, and old versions

B2 never overwrites: replacing a file stores a new version and keeps the old
one, and "deleting" normally only hides a file. Both keep costing storage.
Lockling handles this like so:

- **Recently Deleted.** A deleted file moves to `Sealdrive/trash/` in the
  same bucket and stays there, encrypted, for 30 days. You can restore it in
  the app or from Finder's Trash, and Lockling removes it for good after 30
  days (or when you choose Delete Now). While it is there it counts toward
  your bucket's storage. Lockling asks B2 for real deletes (rclone's
  `hard_delete`), not hidden versions, so the only copy of a deleted file is
  the one in `trash/`. There are no file versions and no share links for B2.
- **Replaced files.** When a file changes, B2 keeps the earlier version.
  Lockling deletes those older versions (and any unfinished uploads) once each
  time it starts, and right after you change your password so an old sealed
  key doesn't stay in the bucket. In between, a replaced file can cost its
  old size for a while.
- For a safety net, set the bucket's **Lifecycle Settings** to **Keep only the
  last version of the file**. Backblaze then deletes old versions on its own,
  a day after they are replaced.

## Limits

- B2 supports a file up to 10 TB. Large files upload in 32 MB parts.
- B2 allows 250 bytes for each part of a file's path, and encrypting a name
  makes it longer (about 1.6 times). A file or folder name longer than about
  140 characters can't be uploaded.
- If the bucket or key is deleted, the app asks you to connect again.
- Backblaze charges per API call as well as storage. Listing and tidying are
  a few calls for most vaults. See Backblaze's price page.

See Backblaze's pages on
[application keys](https://www.backblaze.com/docs/cloud-storage-application-keys)
and [lifecycle rules](https://www.backblaze.com/docs/cloud-storage-lifecycle-rules).
