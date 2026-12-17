# Dropbox setup

Lockling can keep a vault in your Dropbox. In Lockling, choose **Connect
Dropbox**, sign in in the browser, and allow Lockling to use its own folder.
Lockling can only see `Apps/Lockling` in your Dropbox, not your other files.
Use the same Dropbox on your other Macs to reopen the vault with your
Lockling password or recovery key.

Encrypted files sit in `Apps/Lockling/Sealdrive/data/` and the sealed key and
signed file list in `Apps/Lockling/Sealdrive/.appdata/`. File and folder
names are encrypted too. If you also run the Dropbox desktop app, leave
`Apps/Lockling` out of its sync (Selective Sync), or it will copy the
encrypted files to your Mac.

Each provider has its own vault. Signing out and connecting another provider
opens or creates the vault there. It does not migrate any data.

What works differently from Google Drive:

- Deleted files go to Recently Deleted for 30 days, kept in
  `Sealdrive/trash/` in your app folder, still encrypted. They count toward
  your Dropbox space until they are restored or removed. Lockling does this
  itself, so it works the same as on the other providers. There are no file
  versions and no share links in the app. Dropbox also keeps its own history
  for a while (30 days or more, depending on the plan) and shows it under
  Deleted files on dropbox.com. What you find there is still encrypted.
- Changing your password replaces `vault.json`. Dropbox keeps the older copy
  in that file's history for the same period, and Lockling can't remove it
  (Dropbox's API has no call to delete a version). The old password opens
  that old copy until Dropbox drops it. On Google Drive and Backblaze B2
  Lockling deletes the older copies.
- Lockling stops uploads that would go past your Dropbox space.
- Dropbox allows 255 characters for each part of a path, and encrypting a name
  makes it longer (about 1.6 times). A file or folder name longer than about
  140 characters can't be uploaded.

## Configure Dropbox sign-in for a build

A build maintainer makes one Dropbox app. Everyone using the build can then
connect through the browser. The build carries only the public app key. Dropbox
sign-in uses OAuth 2 code flow with PKCE (S256) and a refresh token
(`token_access_type=offline`), so there is no app secret to hide. Do not put
the app secret in `config/dropbox.env` or anywhere in the app.

1. Open the [Dropbox App Console](https://www.dropbox.com/developers/apps) and
   choose **Create app**.
   - API: **Scoped access**.
   - Type of access: **App folder**. The app only sees `Apps/<app name>`.
   - Name: `Lockling`. The name has to be unique among Dropbox apps, and it is
     the folder people see. If `Lockling` is taken, pick another and change
     the "Apps/Lockling" text in Onboarding.swift and this page to match.
2. **Permissions** tab: tick `files.metadata.read`, `files.metadata.write`,
   `files.content.read`, `files.content.write` and `account_info.read`, then
   click **Submit**. These are the scopes the engine asks for; sign-in fails
   if one is missing.
3. **Settings** tab:
   - **Allow public clients (Implicit Grant & PKCE)**: Allow. This is the toggle
     that lets an app without a secret use PKCE.
   - **Redirect URIs**: add `http://localhost:8977/dropbox/callback` and click
     **Add** (the console asks you to confirm an `http` URI). Dropbox allows
     plain `http` only for localhost, which is why the redirect says
     `localhost` and not `127.0.0.1`. Lockling listens on `127.0.0.1:8977`
     for the answer. Port 8977 must be free while someone signs in
     (Cloudflare R2 uses 8976).
   - **Access token expiration**: short-lived (the default).
   - Copy the **App key**.
4. Copy `config/dropbox.env.example` to `config/dropbox.env` and set
   `SEALDRIVE_DROPBOX_APP_KEY` to the app key (letters and numbers only).
   `scripts/build-app.sh` checks it and puts it in the app. Without it the
   build has no **Connect Dropbox** button.
5. Development status. A new app is in development mode: it can be linked
   by up to 500 Dropbox users in total. Dropbox won't review a production
   request before 50 users have linked it, and once it has, you have about two
   weeks to apply (**Apply for production** on the app's Settings tab, with a
   description, icon and branding that follow Dropbox's
   [branding guidelines](https://www.dropbox.com/developers/reference/branding-guide)).
   If it isn't approved in time, Dropbox freezes the app and no new user can
   link it. After approval there is no user limit. Dropbox can change these
   numbers, so check the
   [developer guide](https://www.dropbox.com/developers/reference/developer-guide).

The app keeps the Dropbox sign-in (access and refresh token) in the macOS
login Keychain, never in a file or log. Dropbox access tokens last a few
hours. The engine refreshes them with the refresh token and the app key, and
the app saves each new token to the Keychain.

For more, see [Dropbox's OAuth guide](https://developers.dropbox.com/oauth-guide).
