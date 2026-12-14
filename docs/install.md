# Install an unsigned build

Lockling is built without an Apple Developer ID, so it's **ad-hoc signed and
not notarized**. macOS will block it the first time. This is expected.

## First launch

1. Open `Lockling.dmg` and drag **Lockling** onto **Applications**.
2. Open Lockling from Applications. macOS says it can't check the app for
   malicious software. Click **Done** (or **Cancel**).
3. Open **System Settings → Privacy & Security**. Scroll down to the message
   about Lockling and click **Open Anyway**, then confirm with your password
   or Touch ID.
4. Open Lockling again and click **Open**.

You only do this once per build. On macOS 14 and older you can also
Control-click the app in Finder, choose **Open**, then **Open** again.

## Turn on Lockling in Finder

After you sign in and unlock, macOS asks you to allow Lockling's Finder
location once, as it does for every cloud drive:

1. Click **Open System Settings** in Lockling.
2. Go to **General → Login Items & Extensions → File Providers** (on older
   macOS: **Privacy & Security → Extensions → File Provider**) and switch
   **Lockling** on.
3. Lockling notices by itself and opens Finder at the drive. It's listed
   under **Locations** in Finder's sidebar.

### Upgrading from the Sealdrive build

Lockling is the new name of Sealdrive. Only the visible name changed; the
bundle ID, keychain items, `~/Library/Application Support/Sealdrive/` and the
`Sealdrive` folder in My Drive stay as they were, so your sign-in, password
and files carry over.

1. Quit Sealdrive from its menu bar icon (it finishes uploads first).
2. Move `Sealdrive.app` out of Applications to the Trash, then copy in
   `Lockling.app`. Don't keep both: they share one bundle ID, and only one
   copy may run.
3. Open Lockling. It renames the Finder location to Lockling in place. If
   macOS shows Sealdrive's File Providers switch as off, turn **Lockling** on
   in System Settings.

### Upgrading from a build that used `~/Sealdrive`

Earlier builds showed the drive as a network volume at `~/Sealdrive`. The
new build takes it down on first launch, removes the empty folder, and asks
you to turn Lockling on in Finder as above. Your files in Drive don't
change and nothing uploads again. Files you kept on this Mac stay kept.

If you built the app yourself on the same Mac, macOS usually doesn't block it,
because a local build has no quarantine flag.

**A DMG someone sent you** is quarantined. On Apple silicon an ad-hoc signed
app from it may say it "is damaged and can't be opened". That means "not
notarized", not a broken file. If you trust who built it, run this once after
copying it to Applications:

```sh
xattr -dr com.apple.quarantine /Applications/Lockling.app
```

Building it yourself is safer.

## Building

The app has a Finder extension, so it needs **full Xcode** (the command line
tools alone can't build extensions) and **XcodeGen**, which makes the Xcode
project from `app/project.yml`:

```sh
brew install xcodegen
scripts/build-app.sh          # universal app and DMG in build/
NATIVE=1 scripts/build-app.sh # your Mac's chip only, faster
```

`scripts/build-app.sh --project-only` just writes `app/Sealdrive.xcodeproj`
so you can open it in Xcode. The build signs the app and its extension
ad hoc; no Apple account is needed.

## Keychain prompts

The app keeps your Google sign-in and your key in the login keychain. Each new
ad-hoc build has a new signature, so after an update macOS may ask whether
Lockling may use its keychain items. Click **Always Allow**.

To stop the prompts after rebuilds, make one self-signed code signing
certificate in **Keychain Access → Certificate Assistant → Create a
Certificate** (type: Code Signing), and build with
`SIGN_IDENTITY="<its name>" scripts/build-app.sh` every time.

If Lockling ever finds that the key saved on this Mac doesn't match the key
file in Google Drive, it doesn't delete it. It renames the keychain item to
`master-key-<vault id>-set-aside-<date>` and tells you. Keep that item until
your files open again.

## Where things live

| What | Where |
|---|---|
| The drive in Finder | Finder sidebar → Locations → Lockling (stored under `~/Library/CloudStorage/`) |
| Files on their way to and from Drive | `~/Library/Caches/Sealdrive/<vault id>/` (left out of backups, removed on sign-out) |
| Finder item list, engine address for the extension | `~/Library/Application Support/Sealdrive/` |
| Engine log | `~/Library/Logs/Sealdrive/engine.log` |
| Google sign-in and key | Login keychain, items named `Lockling (...)` (`Sealdrive (...)` on installs from before the rename) |
| Encrypted files | Google Drive → My Drive → `Sealdrive/data` |
| Password-locked key | Google Drive's hidden app folder, `vault.json` |

## Uninstall

1. In Lockling, open **Settings → Drive → Remove Lockling from Finder**
   (or Sign Out). Do this before deleting the app, or macOS keeps an empty
   Lockling location in Finder's sidebar.
2. Quit Lockling from its menu bar icon (it finishes uploads first).
3. Delete Lockling from Applications, then the folders in the table above.
4. In Keychain Access, delete the items named `Lockling (...)` (`Sealdrive (...)` on installs from before the rename).
5. To remove the files from Google too, delete the `Sealdrive` folder in My
   Drive, and remove Lockling under <https://myaccount.google.com/connections>,
   which also deletes the hidden app folder.
