# Cloudflare R2 setup

Lockling can store a vault in a private Cloudflare R2 bucket. In Lockling,
choose **Connect Cloudflare R2**, authorize the app in your browser, then
select the account and bucket. Use the same account and bucket on your other
Macs to reopen the vault with your Lockling password or recovery key.

Enable R2 and create a private bucket in the default jurisdiction in your Cloudflare account before
connecting. A dedicated bucket makes it easier to keep Lockling's files
together. The app uses `Sealdrive/data/` for encrypted files and names
and `Sealdrive/.appdata/` for the sealed key and signed file list. Keep
the bucket private, including its public development URL and custom domains.

Each provider has its own vault. Signing out and connecting another provider
opens or creates the vault there. It does not migrate any data.

R2 deletes are permanent. Recently Deleted, file versions and share links
use Google Drive features and are currently available only on Google Drive.
The R2 REST API caps uploads at 300 MB per encrypted object, including
encryption overhead. See the [R2 upload API](https://developers.cloudflare.com/api/r2/objects/methods/put/).

## Configure R2 sign-in for a build

A build maintainer registers an OAuth client once. Everyone using the build
can then connect through the browser without entering a URL, API token, or
S3 key.

1. In Cloudflare, open **Manage Account → OAuth clients**. Create a client
   with token endpoint authentication method `none` and authorization code
   with PKCE S256. Enable the refresh token grant and
   register the exact redirect URI `http://127.0.0.1:8976/cloudflare/callback`.
2. Set required permissions for listing accounts and buckets and reading,
   writing, and deleting bucket objects. Use **Account Read**, **Workers R2
   Storage Metadata Read**, and **Workers R2 Storage Bucket Item Write** where
   available. Check the available OAuth scopes and their IDs using
   [List OAuth Scopes](https://developers.cloudflare.com/api/iam/oauth-scopes/methods/list/).
   These permissions can apply to other buckets in the authorized account.
   Lockling directs its object calls to the bucket selected in the app.
3. Copy `config/cloudflare.env.example` to `config/cloudflare.env`. Set the
   public client ID and the space-separated API scope IDs registered in the
   previous step. Lockling includes `offline_access` automatically. Run
   `scripts/build-app.sh` to embed this configuration. The app keeps the
   resulting user tokens in the macOS login Keychain.
4. For distribution outside the Cloudflare account that owns the OAuth
   client, verify the publisher domain and promote the client to public
   visibility before shipping the build.

See [Cloudflare's OAuth setup documentation](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/).
