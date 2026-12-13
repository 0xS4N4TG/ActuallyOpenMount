# Set up Google sign-in

> **Use the same Google client on every Mac.** With app-only access, Google
> only shows an app the files made by the same Google Cloud project. A build
> with a different client ID can't see your key or your encrypted files, and
> to it your Drive looks empty. Copy the same `config/google.env` to every
> Mac you build on, and don't delete or remake the Cloud project. If a build
> finds encrypted files but no key, Sealdrive refuses to make a new key and
> tells you this.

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

   Add nothing else. Both are **non-sensitive** scopes, which is what keeps
   Sealdrive on Google's light review (see below). `drive.file` only lets
   Sealdrive see files it made itself, never the rest of your Drive.
   `drive.appdata` is the hidden app folder where the password-locked key is
   kept. Don't add `drive`, `drive.readonly` or `drive.metadata`: those are
   restricted scopes and bring a much stricter review.
4. Under **Audience** (or **Test users**), add the Google accounts that will
   use the app. While the app is in **Testing**, only those accounts can sign
   in, and Google asks them to sign in again every 7 days.

   To avoid the 7-day sign-in, press **Publish app**. That's enough for a
   personal build.

## If other people will use your build: basic verification

Because Sealdrive only uses non-sensitive scopes, publishing it for anyone
needs Google's **basic (brand) verification**, not the restricted-scope
review. There is no fee. Google asks for:

- a **homepage** for the app (a simple page is fine, for example a GitHub
  Pages site),
- a **privacy policy** page, linked from the homepage, that says what the app
  does with Google data (Sealdrive: it stores only encrypted files and an
  encrypted key in the user's own Drive, and sends nothing to any other
  server),
- an **authorised domain** for both pages, verified as yours in Google Search
  Console,
- the app name and logo, matching what the homepage shows.

Fill these in under **Branding**, add the domain under **Authorised
domains**, then submit from **Verification centre**.

When people sign in, Google may show each permission with its own tick box.
Sealdrive needs both; if one is left unticked, the app says so and asks them
to sign in again.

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
| `drive.file` | Make and read the encrypted files in the `Sealdrive` folder of My Drive, move them to the bin and restore them (Recently Deleted), list and restore versions. |
| `drive.appdata` | Keep `vault.json` (your password-locked key) in Drive's hidden app folder. |

Sign-in uses Google's loopback flow: the app opens your browser, Google sends
you back to `http://127.0.0.1:<random port>` on your own Mac, and the engine
keeps the refresh token. The app saves it in your login keychain.

Quick search runs on your Mac over the decrypted file names, so it needs no
extra Google access. Files that were already in your Drive before Sealdrive
aren't visible to it; see "Files already in your Google Drive" in the README.
