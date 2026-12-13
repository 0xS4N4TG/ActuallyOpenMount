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

## Keychain prompts

The app keeps your Google sign-in and your key in the login keychain. Each new
ad-hoc build has a new signature, so after an update macOS may ask whether
Sealdrive may use its keychain items. Click **Always Allow**.

## Where things live

| What | Where |
|---|---|
| The drive in Finder | `~/Sealdrive` (change it in Settings → Drive) |
| Downloaded file cache | `~/Library/Caches/Sealdrive/<vault id>/` |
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
