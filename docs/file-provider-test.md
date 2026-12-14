# Testing the File Provider build on a Mac

The File Provider rewrite (branch `file-provider`) was written and its engine
tested on Linux. Nothing on the Mac side has been compiled or run yet. This
is the one list to go through, in order. Note anything that fails, with the
step number, and the engine log (`~/Library/Logs/Sealdrive/engine.log`) or
`log stream --predicate 'subsystem BEGINSWITH "io.github.0xs4n4tg.sealdrive"'`.

## 1. Tools

```sh
xcode-select -p            # must point into Xcode.app, not CommandLineTools
brew install xcodegen go
git fetch && git switch file-provider
scripts/test.sh            # engine tests
```

## 2. Phase 0 checks (spike app)

Build and run `spikes/fp-phase0` as its README says, then fill in the table
in `docs/prd-file-provider.md`, section 3:

1. A 500 MB video in the spike location starts playing in QuickTime before
   it has fully downloaded.
2. Copying a file into the spike location reaches the spike's local server.
3. Keep Downloaded in Finder: what the spike logs (which call, which field).
4. The spike app sees the location turn on in System Settings without a
   restart.

## 3. Build the app

```sh
NATIVE=1 scripts/build-app.sh
codesign -dv --entitlements - build/Sealdrive.app/Contents/PlugIns/SealdriveFileProvider.appex
pluginkit -m -p com.apple.fileprovider-nonui | grep -i sealdrive
```

The build must finish, the extension must show its three entitlements, and
`pluginkit` must list it. Fix compile errors here first; expect a few.

## 4. First run

1. If an older build is installed and connected, leave it connected and quit
   it. Then open the new build: `~/Sealdrive` should be unmounted and gone.
2. Sign in, unlock. The "Turn on Sealdrive in Finder" step appears.
3. Open System Settings from the button, switch Sealdrive on. The app moves
   on by itself and Finder opens at the drive, listed under Locations.

## 5. Reading

1. All files show, at zero bytes (Get Info: "Zero bytes on disk").
2. Open a document and a large video; the video starts before it finishes
   downloading.
3. Remove Download on a file frees its space (Get Info).
4. A file added from another Mac, or the web, appears within about a minute.
5. Settings shows "On in Finder" and the space used on this Mac;
   Free Up Space Now removes downloaded copies but not kept ones.

## 6. Writing

1. Save from TextEdit, Pages and Preview; reopen each file.
2. Drag in a folder of about 1,000 small files; uploads show in the menu bar.
3. Pause uploads, add a file, resume.
4. Rename and move files and folders in Finder; the Files tab agrees.
5. Delete a file: it shows in Finder's Trash and in Recently Deleted;
   restore it from each.
6. Edit the same file on two Macs: one keeps it, the other gets
   "Name (conflicted copy, Mac, date).ext".
7. Drop a file on the menu bar icon; it lands in the drive.

## 7. The rest of the parity list

1. Keep on This Mac in the app: Finder shows the item as kept and downloads
   it. Keep Downloaded in Finder: the app's Offline tab shows it.
2. Quick search ⌃⌥O: results open and reveal in the Finder location.
3. Versions: restore one; Finder shows the restored content.
4. Second Mac with the password; recovery key.
5. Open at login.
6. Settings → Remove Sealdrive from Finder: it leaves the sidebar; Add to
   Finder brings it back. Sign Out removes it too.

## 8. Things only a Mac run can settle

- Whether macOS 13 and 14 accept the extension as built (the code avoids
  newer APIs except domain `userInfo`, which is macOS 15 only).
- Whether the app can list downloaded items for Free Up Space Now.
- How Keep Downloaded arrives (step 2.3); the extension reads it only on a
  change that carries nothing else, so a rename never drops a pin.
- Whether re-imported items after a reset are matched or copied twice.
