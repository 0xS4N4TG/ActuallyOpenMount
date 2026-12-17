# Cloudflare R2 setup

Lockling can store a vault in a private Cloudflare R2 bucket. In Lockling,
choose **Connect Cloudflare R2**. On the consent screen, enable
**Account API Tokens Write** before authorizing Lockling. When you return
to the app, select the account and bucket. Use the same account and bucket on your other
Macs to reopen the vault with your Lockling password or recovery key.

Enable R2 and create a private bucket in your Cloudflare account’s default
jurisdiction before connecting. A dedicated bucket keeps Lockling’s files
together. The app uses `Sealdrive/data/` for encrypted files and names
and `Sealdrive/.appdata/` for the sealed key and signed file list. Keep
the bucket private, including its public development URL and custom domains.

Each provider has its own vault. Signing out and connecting another provider
opens or creates the vault there. It does not migrate any data.

Deleted files go to Recently Deleted for 30 days, like on Google Drive. They
wait in `Sealdrive/trash/` in your own bucket, still encrypted, so they count
toward the bucket's storage until they are restored or removed. Every Mac
that opens the vault sees the same Recently Deleted, and Lockling empties
items older than 30 days itself while it is running. Lockling doesn't use
R2 lifecycle rules, so its token needs no more than object read and write.
File versions and share links use Google Drive features and are currently
available only on Google Drive.
Lockling uses the S3-compatible API and uploads large encrypted files in
parts. R2 permits up to 4.995 TiB per uploaded object, including encryption
overhead. See [R2 limits](https://developers.cloudflare.com/r2/platform/limits/).

## Configure R2 sign-in for a build

A build maintainer registers an OAuth client once. Everyone using the build
can then connect through the browser without entering a URL, API token, or
S3 key.

1. In Cloudflare, open **Manage Account → OAuth clients**. Create a client
   with token endpoint authentication method `none` and authorization code
   with PKCE S256. Enable the refresh token grant and
   register the exact redirect URI `http://127.0.0.1:8976/cloudflare/callback`.
2. Set required scopes for listing accounts and buckets, accessing bucket
   objects, and provisioning account API tokens. The relevant permissions
   are **Account Read**, **Workers R2 Storage Metadata Read**, **Workers R2
   Storage Bucket Item Write**, and **Account API Tokens Write**. Use the
   registered client's scope IDs from [List OAuth Scopes](https://developers.cloudflare.com/api/iam/oauth-scopes/methods/list/).
   Verify that the client supports the token-provisioning grant and that the
   connecting Cloudflare user can provision account API tokens. Cloudflare
   [announced the grant](https://developers.cloudflare.com/changelog/post/2026-10-01-account-api-token-provisioning/)
   for its CLI first. Confirm that the Lockling client can create a
   bucket-scoped token before distributing the build.
3. Copy `config/cloudflare.env.example` to `config/cloudflare.env`. Set the
   public client ID and the space-separated API scope IDs registered in the
   previous step. Lockling includes `offline_access` automatically. Run
   `scripts/build-app.sh` to embed this configuration. The app keeps the
   OAuth tokens in the macOS login Keychain. The engine uses them to mint
   an eight-hour credential restricted to objects in the chosen bucket.
   That S3 credential stays in engine memory. Lockling waits for it to work
   before using the drive, renews it as needed, and attempts to revoke its
   credentials on sign-out or normal app exit. When permitted to list tokens,
   it also removes expired tokens issued by the same OAuth client for that bucket.
4. For distribution outside the Cloudflare account that owns the OAuth
   client, verify the publisher domain and promote the client to public
   visibility before shipping the build.

See [Cloudflare's OAuth setup documentation](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/).
