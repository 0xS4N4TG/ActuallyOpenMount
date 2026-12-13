# Install an unsigned build

Sealdrive is built without an Apple Developer ID, so it's **ad-hoc signed and
not notarized**. macOS will block it the first time. This is expected.

## First launch

1. Open `Sealdrive.dmg` and drag **Sealdrive** onto **Applications**.
2. Open Sealdrive from Applications. macOS says it can't check the app for
   malicious software. Click **Done** (or **Cancel**).
3. Open **System Settings → Privacy & Security**. Scroll down to the message
   about Sealdrive and click **Open Anyway**, then confirm with your password
   or Touch ID.
4. Open Sealdrive again and click **Open**.

You only do this once per build. On macOS 14 and older you can also
Control-click the app in Finder, choose **Open**, then **Open** again.

If you built the app yourself on the same Mac, macOS usually doesn't block it,
because a local build has no quarantine flag.

**A DMG someone sent you** is quarantined. On Apple silicon an ad-hoc signed
app from it may say it "is damaged and can't be opened". That means "not
notarized", not a broken file. If you trust who built it, run this once after
copying it to Applications:

```sh
xattr -dr com.apple.quarantine /Applications/Sealdrive.app
```

Building it yourself is safer.

## Building: Xcode or not

`scripts/build-app.sh` makes a universal app (Apple silicon and Intel) when
full Xcode is installed. With only the command line tools it builds for your
Mac's own chip and says so.

## Keychain prompts

The app keeps your Google sign-in and your key in the login keychain. Each new
ad-hoc build has a new signature, so after an update macOS may ask whether
Sealdrive may use its keychain items. Click **Always Allow**.

To stop the prompts after rebuilds, make one self-signed code signing
certificate in **Keychain Access → Certificate Assistant → Create a
Certificate** (type: Code Signing), and build with
`SIGN_IDENTITY="<its name>" scripts/build-app.sh` every time.

If Sealdrive ever finds that the key saved on this Mac doesn't match the key
file in Google Drive, it doesn't delete it. It renames the keychain item to
`master-key-<vault id>-set-aside-<date>` and tells you. Keep that item until
your files open again.

## Where things live

| What | Where |
|---|---|
| The drive in Finder | `~/Sealdrive` (change it in Settings → Drive) |
| Downloaded file cache | `~/Library/Caches/Sealdrive/<vault id>/` (left out of backups, removed on sign-out) |
| Offline folder list | `~/Library/Application Support/Sealdrive/` |
| Engine log | `~/Library/Logs/Sealdrive/engine.log` |
| Google sign-in and key | Login keychain, items named `Sealdrive (...)` |
| Encrypted files | Google Drive → My Drive → `Sealdrive/data` |
| Password-locked key | Google Drive's hidden app folder, `vault.json` |

## Uninstall

1. Quit Sealdrive from its menu bar icon (it finishes uploads first).
2. Delete Sealdrive from Applications, then the folders in the table above.
3. In Keychain Access, delete the items named `Sealdrive (...)`.
4. To remove the files from Google too, delete the `Sealdrive` folder in My
   Drive, and remove Sealdrive under <https://myaccount.google.com/connections>,
   which also deletes the hidden app folder.
