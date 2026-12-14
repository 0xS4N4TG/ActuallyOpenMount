# File Provider phase 0 spike

The four checks in `docs/prd-file-provider.md` section 10, phase 0, that need
a Mac. The fifth (item store) is settled on paper below. Everything here is
throwaway and is deleted in phase 5.

## Run it

You need Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Go.

1. Make a test folder with a few small files, one large video (500 MB or
   more, for example an `.mp4` or `.mov`), and a small file named
   `keep-test.txt`:

   ```sh
   mkdir -p ~/SpikeFiles && echo hello > ~/SpikeFiles/keep-test.txt
   ```

2. Start the stand-in engine and leave it running. Every check prints a
   `CHECK n` line here:

   ```sh
   cd spikes/fp-phase0/server && go run . -dir ~/SpikeFiles
   ```

3. Build and open the app:

   ```sh
   cd spikes/fp-phase0 && xcodegen generate
   xcodebuild -project SealdriveSpike.xcodeproj -scheme SealdriveSpike -configuration Debug \
     -derivedDataPath build CODE_SIGN_IDENTITY=- build
   cp -R build/Build/Products/Debug/SealdriveSpike.app /Applications/
   open /Applications/SealdriveSpike.app
   ```

4. In the app: **Add domain**, then **Open System Settings** and turn on
   SealdriveSpike under File Providers.

## The checks

| # | What to do | What to write down |
|---|---|---|
| 4 | Before turning it on in System Settings, press **Refresh status**. Turn it on, then watch the app. | `userEnabled` and `probe` before and after. Does the app log `NSFileProviderDomainDidChange` on its own? |
| 1 | In Finder, open the large video in QuickTime. Note the time until it plays. Also try IINA or VLC if installed. | Do `CHECK 1` lines show ranges (`bytes=…`) or one `whole file`? Does playback start before the whole file arrives? |
| 2 | Drag a file into SealdriveSpike in Finder. Then edit `keep-test.txt` in TextEdit and save. | `CHECK 2` lines with the byte counts; the file appears in `~/SpikeFiles/uploads/`. |
| 3 | Look at `keep-test.txt`: is it downloaded without opening it? Then right-click another file and pick **Keep Downloaded** (macOS 15 and later). In the app, type a file name and press **Request download**. | Did keep-test.txt download by itself? What `modifyItem … changedFields` and `CHECK 3` lines does Keep Downloaded produce? Does Request download fetch the file? |

If **Add domain** fails because the app isn't sandboxed, say so: the real
Sealdrive app isn't sandboxed, so that answer matters.

The extension's own log is in Console.app; filter on `SealdriveSpike`.

## Check 5: item store, decided on paper

**bbolt** (`go.etcd.io/bbolt`). It is pure Go (no cgo, so the engine still
cross-compiles), already in the engine's dependency tree through rclone, and
a single-writer key/value store fits an ID map plus an append-only change
journal. SQLite in pure Go (`modernc.org/sqlite`) would add a large
transpiled dependency for queries the item store doesn't need.

## What the documentation already says

- **Check 3:** `NSFileProviderItem.contentPolicy` (macOS 13+) with
  `.downloadEagerlyAndKeepDownloaded` is Apple's way for a provider to keep
  an item downloaded; `requestDownloadForItem` only queues a download
  ([Apple forum, engineer answer](https://developer.apple.com/forums/thread/762894)).
  `NSFileProviderItemFields` has no content-policy field, so how Finder's
  Keep Downloaded action (macOS 15+) reaches the extension is what the spike
  has to show.
- **Check 4:** `NSFileProviderDomain.userEnabled` plus the
  `NSFileProviderDomainDidChange` notification is Apple's answer
  ([Apple forum, engineer answer](https://developer.apple.com/forums/thread/784397)).
  The docs say `userEnabled` defaults to true, while the PRD saw "Sync is
  not enabled" (-2011) before consent, so the spike reads both.
- **Check 1:** `fetchPartialContents` exists from macOS 12.3. The returned
  range must be aligned to the system's alignment and sit at its real
  offset in a (sparse) temp file
  ([Apple docs](https://developer.apple.com/documentation/fileprovider/nsfileproviderpartialcontentfetching/fetchpartialcontents(for:version:request:minimalrange:aligningto:options:completionhandler:))).
  One developer reported VLC stopped asking for partial content
  ([Apple forum](https://developer.apple.com/forums/thread/761182)), so the
  full-download fallback stays.
