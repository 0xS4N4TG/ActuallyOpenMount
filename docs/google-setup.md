# Set up Google sign-in

Sealdrive signs in with Google using an OAuth client that **you** own. This
takes about ten minutes, once. Nobody else's server is involved: the app
talks straight to Google from your Mac.

## 1. Make a Google Cloud project

1. Open <https://console.cloud.google.com/> and sign in.
2. Click the project picker at the top, then **New project**. Name it
   `Sealdrive` and click **Create**.

## 2. Turn on the Google Drive API

1. In the new project, open **APIs & Services → Library**.
2. Search for **Google Drive API**, open it, and click **Enable**.

## 3. Set up the consent screen

1. Open **APIs & Services → OAuth consent screen** (in newer consoles this is
   **Google Auth Platform → Branding / Audience / Data access**).
2. User type: **External**. App name: `Sealdrive`. Add your email as the
   support and developer contact.
3. Under **Data access** (or **Scopes**), add exactly these two:
   - `https://www.googleapis.com/auth/drive.file`
   - `https://www.googleapis.com/auth/drive.appdata`

   Both are "non-sensitive" scopes. `drive.file` only lets Sealdrive see
   files it made itself, never the rest of your Drive. `drive.appdata` is the
   hidden app folder where the password-locked key is kept.
4. Under **Audience** (or **Test users**), add the Google accounts that will
   use the app. While the app is in **Testing**, only those accounts can sign
   in, and Google asks them to sign in again every 7 days.

   To avoid the 7-day sign-in, press **Publish app**. Because both scopes are
   non-sensitive, Google doesn't need to review the app, but it may show an
   "unverified app" screen until you verify the brand. That's normal for a
   personal build.

## 4. Make the OAuth client

1. Open **APIs & Services → Credentials → Create credentials → OAuth client ID**
   (or **Google Auth Platform → Clients → Create client**).
2. Application type: **Desktop app**. Name: `Sealdrive for Mac`.
3. Click **Create**, then copy the **Client ID** and **Client secret**.

   For a desktop app the "secret" isn't really secret: Google expects it to
   ship inside the app. Sealdrive also uses PKCE and a random local port for
   each sign-in.

## 5. Put the client into your build

```sh
cp config/google.env.example config/google.env
# edit config/google.env and paste the two values
scripts/build-app.sh
```

`config/google.env` is ignored by git, so your values don't end up in the
repository.

## What the app asks Google for

| Scope | Why |
|---|---|
| `drive.file` | Make and read the encrypted files in the `Sealdrive` folder of My Drive, move them to the bin, list versions. |
| `drive.appdata` | Keep `vault.json` (your password-locked key) in Drive's hidden app folder. |

Sign-in uses Google's loopback flow: the app opens your browser, Google sends
you back to `http://127.0.0.1:<random port>` on your own Mac, and the engine
keeps the refresh token. The app saves it in your login keychain.
