# PRD: Sealdrive on File Provider

Status: approved for execution · Owner: Sanat · Written 14 December 2026

## 1. Summary

Sealdrive today shows the drive in Finder through a local NFS server mounted
at `~/Sealdrive`. It works, but it doesn't feel like a cloud drive: dragging
copies, Finder shows a "Sealdrive.localhost" server, files stay on the Mac
for 30 days, and there are no cloud badges or "Remove Download".

This project replaces NFS completely with Apple's File Provider framework,
the system behind iCloud Drive, Dropbox and Google Drive for desktop. After
it ships:

- **Sealdrive** appears under Finder's **Locations**, like iCloud Drive.
- Every file shows its real name and size but takes **zero bytes** until
  opened, with cloud badges.
- Finder's own **Download Now**, **Remove Download** and **Keep Downloaded**
  work on Sealdrive files.
- Big files stream: opening a video downloads only the parts that play.
- Encryption, keys, Google Drive storage, uploads, integrity checks,
  Recently Deleted and versions keep working as they do today.

The app stays **unsigned** (ad-hoc). That was tested and works (section 3).

## 2. Goals and non-goals

### Goals

1. Finder experience on par with iCloud Drive and OpenMount: one Finder
   location, zero-byte files, on-demand download, system download and evict
   actions, progress shown by Finder.
2. Remove the NFS stack entirely: `internal/mount`, `third_party/go-nfs`,
   the loopback-port and peer checks, the `~/Sealdrive` mount point.
3. Keep every existing feature in section 7 working.
4. Stay distributable without a paid Apple Developer account.

### Non-goals

- **Files staying in place on the Desktop or in Documents.** Only iCloud can
  do that on current macOS. Every third-party File Provider app, Dropbox and
  Google Drive included, lives in its own Finder location.
- **Copying OpenMount's visual design.** Sealdrive matches OpenMount's
  workflow and features. Its screens, icons, colours and wording stay its
  own. OpenMount is a commercial product; a look-alike would put the public
  repo and everyone who distributes it at legal risk (trade dress), and the
  README already commits to "features and flow, not its branding". UI work
  in this project aims for the same fluid quality, designed fresh.
- Windows or Linux clients.
- Share links (unchanged: files are encrypted, a Drive link is useless).
- Notarization. Tracked separately; needs an Apple Developer account.

## 3. What has been verified

Tested on macOS 26.5 (25F84), Xcode 26.2, with a throwaway app
(`FPSpike`: host app plus `NSFileProviderReplicatedExtension`), ad-hoc
signed, `TeamIdentifier=not set`, no App Group, entitlements limited to
`com.apple.security.app-sandbox`, `com.apple.security.network.client` and one
read-only temporary exception.

| Check | Result |
|---|---|
| Build app and extension with `CODE_SIGN_IDENTITY=-` | Pass |
| `pluginkit` registers the extension | Pass |
| `NSFileProviderManager.add(domain)` | Pass, `~/Library/CloudStorage/FPSpike-FPSpike` created |
| Domain before user consent | `FP -2011 "Sync is not enabled"` (`domainDisabled`), expected for every provider |
| After enabling in System Settings → General → Login Items & Extensions → File Providers | Finder lists the file, contents served by the extension |
| Extension reads config from domain `userInfo` (macOS 15+) | Pass |
| Extension reads config from a file in its own container | Pass, no prompt (written from Terminal) |
| Extension reads `~/Library/Application Support/SealdriveSpike/engine.json` via temporary exception | Pass |
| Sandboxed extension calls a token-protected HTTP server on `127.0.0.1` | Pass, HTTP 200 with each of the three config methods |

`docs/security.md` currently says a File Provider extension needs an App
Group and therefore a Team ID. That is wrong for macOS 26 and is corrected
in phase 5.

### Phase 0 results

Written down after the run on a Mac (`spikes/fp-phase0`, steps in
`docs/file-provider-test.md`). Item store: **bbolt** (pure Go, chosen without
the run; one file per vault).

| Check | macOS 13 | 14 | 15 | 26 |
|---|---|---|---|---|
| 1. QuickTime plays a 500 MB file before it is fully fetched | | | | |
| 2. Extension streams a new file to a local HTTP server | | | | |
| 3. How Keep Downloaded reaches the extension | | | | |
| 4. App sees the domain turn on (`userEnabled`, notification) | | | | |

Not yet verified (each gets a check in phase 0): partial content fetching
for streaming, how the extension hands uploaded file contents to the engine,
the "Keep Downloaded" API surface, and detecting the consent state from the
app.

## 4. User experience

### First run

1. Open Sealdrive. If macOS blocks it, the install page explains
   `xattr -dr com.apple.quarantine /Applications/Sealdrive.app`.
2. Sign in with Google (unchanged).
3. Choose a password, save the recovery key (unchanged).
4. **New: "Turn on Sealdrive in Finder".** The app adds the File Provider
   domain, then shows one screen: a short explanation, an **Open System
   Settings** button that opens Login Items & Extensions, and a live status
   that flips to "Sealdrive is on" when the user enables it. The screen
   doesn't continue until it is on.
5. Finder opens at the Sealdrive location. Done.

### Every day

- **Finder sidebar → Locations → Sealdrive.** Contents show with cloud
  badges and real sizes. Get Info shows "0 bytes on disk" for online-only
  files.
- **Open a file:** Finder shows a download progress ring on the icon, then
  opens it. Large media starts playing while it streams.
- **Add files:** drag in (copies, as with any cloud drive), ⌘-drag to move,
  save from apps, or drop on the menu bar icon. Upload progress shows in
  Finder and the menu bar.
- **Right-click a file or folder:** Download Now, Remove Download, Keep
  Downloaded (where macOS offers it), plus Sealdrive actions from the app
  (Versions, Show in Sealdrive).
- **Space:** opened files stay until macOS needs space or the user picks
  Remove Download. Settings has "Free up space now".
- **Another Mac:** sign in, type the password, enable in System Settings.
  Files appear online-only; nothing downloads until opened.

### Menu bar and window

The existing menu bar view and window tabs (Drive, Files, Offline, Recently
Deleted, Settings) stay, adapted:

- **Drive:** storage used, "N items · X on this Mac", upload progress with
  pause and time left, **Open in Finder**.
- **Files:** the in-app browser stays for search, versions and restore.
  "Keep on This Mac" becomes the File Provider pin (section 6.6).
- **Offline:** lists pinned items.
- **Settings:** drive location setting removed (the system owns the
  location). Adds the File Provider on/off status with a link to System
  Settings, and "Free up space now".

Visual polish targets: native SwiftUI materials, smooth transitions on state
changes, live progress without flicker, no layout jumps, dark and light
mode. All Sealdrive's own design.

## 5. Architecture

```
Finder / apps
     │  file system calls in ~/Library/CloudStorage/Sealdrive-*
     ▼
fileproviderd (macOS)
     │  NSFileProviderReplicatedExtension calls
     ▼
SealdriveFileProvider.appex (Swift, sandboxed)          Sealdrive.app (Swift)
     │  HTTP on 127.0.0.1 + bearer token                     │ launches, owns UI
     ▼                                                       ▼
sealdrive-engine (Go, not sandboxed) ◄───────────────── control API (existing)
  ├─ item store: ID ⇄ path, versions, change journal   (new)
  ├─ File Provider API: /fp/*                           (new)
  ├─ rclone crypt + Drive backend, upload gate          (existing)
  ├─ integrity tracker, vault, cloud (bin, versions)    (existing)
  └─ cache: short-lived staging only                    (changed)
```

### 5.1 Processes

- **Sealdrive.app** launches the engine as today, adds and maintains the
  File Provider domain, owns onboarding, menu bar and window.
- **Engine** keeps running while the app runs. It serves the existing
  control API and the new `/fp/*` API on the same `127.0.0.1` listener and
  token.
- **Extension** is started and stopped by `fileproviderd`, not by the app.
  It holds no keys and does no crypto. It translates File Provider calls
  into `/fp/*` requests.

### 5.2 How the extension finds the engine

Primary: the engine writes `~/Library/Application Support/Sealdrive/fp-endpoint.json`
(mode 0600) with `{port, token, engineGen}` every time it starts. The
extension reads it through a read-only temporary exception entitlement for
that one folder (verified, method C). The extension re-reads it when a
request fails with a connection error or 401, so engine restarts are
transparent.

Fallback: domain `userInfo` (verified on macOS 15+, method A), set by the app
when it adds or updates the domain.

If the engine is not running, the extension returns
`NSFileProviderError.serverUnreachable` so Finder shows the files as
unavailable rather than failing silently, and the app is relaunched by the
user (or by a login item, see Open at login).

### 5.3 Security model

- The token stays a random per-launch secret. Anyone who can read
  `fp-endpoint.json` already runs as the user and can read the keychain the
  same way, so this doesn't widen access.
- The NFS listener, its port checks and the `lsof`/`netstat` peer checks are
  removed. The only listener left is the token-protected control API.
- **Decrypted data on disk:** materialized files live in
  `~/Library/CloudStorage/` like any cloud drive's, plus short-lived staging
  in the engine cache. FileVault advice stays in onboarding.
- `docs/security.md` is rewritten for the new model in phase 5.

## 6. Functional requirements

### 6.1 Item identity

- Every file and folder gets a stable `NSFileProviderItemIdentifier`. Root
  maps to `.rootContainer`, the Drive bin to `.trashContainer`.
- Identifier = a random 128-bit ID minted by the engine on first sight, kept
  in an on-disk item store keyed by vault ID
  (`~/Library/Application Support/Sealdrive/items-<vaultID>.db`, bbolt or
  SQLite, decision in phase 0).
- Renames and moves done through Sealdrive keep the ID. Changes seen from
  other Macs are matched by the Drive file ID of the encrypted object (from
  the rclone Drive backend), so a rename on Mac A is a rename on Mac B, not
  delete plus create.
- Item version: `contentVersion` = hash of (encrypted size, modtime, Drive
  md5 or revision ID); `metadataVersion` = hash of (name, parent, content
  version). Defined in phase 1.

### 6.2 Enumeration and changes

- `enumerateItems`: pages of 200 items per container, page token = opaque
  cursor.
- `enumerateChanges`: the engine keeps a change journal with a monotonically
  increasing sequence number; the sync anchor is that number plus the
  engine's journal epoch. An anchor from an old epoch returns
  `.syncAnchorExpired` so the system re-enumerates.
- Remote changes: the engine polls Drive changes (rclone's `ChangeNotify`,
  today every 30 s) and appends to the journal, then calls
  `NSFileProviderManager.signalEnumerator(for: .workingSet)` through the app.
  Target: a change made on another Mac appears in Finder within 60 s.

### 6.3 Downloading (fetchContents)

- `GET /fp/content?id=&version=` streams the decrypted file. The extension
  writes it to a temp file in its container and returns that URL.
- Integrity checks run on every download, as now; a failed check returns an
  error and the file doesn't open.
- **Streaming:** implement `NSFileProviderPartialContentFetching`
  (`fetchPartialContents`) backed by `GET /fp/content` with a Range header,
  so large media opens without a full download. Confirm behaviour in phase 0;
  if Finder doesn't use partial fetching for a given app, full download is
  the fallback.
- Progress: report bytes through the returned `Progress` so Finder shows the
  ring.

### 6.4 Uploading (createItem, modifyItem)

- The extension streams the content URL it receives to
  `PUT /fp/content?parent=&name=` (create) or `PUT /fp/content?id=&base=`
  (modify). The engine writes it through the existing VFS and upload gate,
  so pause/resume and the upload progress stay.
- Folders, renames, moves: `POST /fp/item` with changed fields only.
- Conflicts: if `baseVersion` doesn't match the engine's current version,
  the engine keeps both: the incoming file is saved as
  `Name (conflicted copy, <Mac name>, <date>).ext`. Never silently
  overwrite.
- The extension returns the item only after the engine has accepted the
  bytes into its staging area; the upload to Drive continues in the
  background and reports through the upload status.

### 6.5 Deleting

- `deleteItem` moves the encrypted object to the Drive bin (existing
  `/files/delete` behaviour). Recently Deleted keeps working for 30 days.
- Items in the Drive bin appear under `.trashContainer` so Finder's own Trash
  integration works. Restore from either Finder or the app.

### 6.6 Keep Downloaded (offline)

- "Keep on This Mac" in the app and Finder's Keep Downloaded map to the same
  state. Use the system pin/content policy API where the macOS version
  offers it; otherwise the app calls `requestDownloadForItem` on the item
  and marks it so the engine reports it as pinned and never asks the system
  to evict it. Exact API chosen in phase 0.
- The old engine-side pin list and keep-warm loop are removed.

### 6.7 Space

- `Remove Download` and system eviction handled by macOS.
- Settings "Free up space now" calls `evictItem` for every non-pinned
  materialized item.
- Engine cache becomes staging only: decrypted bytes are deleted once the
  extension has received them (download) or the upload to Drive is
  confirmed (upload). Size cap 2 GB, oldest staging first.

### 6.8 Search, versions, Recently Deleted

- Quick search (⌃⌥O) keeps using the engine index; results open the item in
  Finder via `NSFileProviderManager.getUserVisibleURL`.
- Versions and restore keep their app UI. Restoring bumps the content
  version and signals the enumerator.

### 6.9 Errors Finder should show

| Situation | Extension returns |
|---|---|
| Engine not running | `serverUnreachable` |
| Signed out / vault locked | `notAuthenticated` |
| Drive quota full | `insufficientQuota` |
| Item gone remotely | `noSuchItem` |
| Upload paused | accept locally, queue; status in app |
| Integrity check failed | `NSCocoaErrorDomain` read error, logged in engine |

### 6.10 Lifecycle

- Sign out: app removes the domain (`NSFileProviderManager.remove`), engine
  wipes staging and item store for that vault.
- Uninstall: documented steps (remove domain via app first, then delete the
  app). The app adds a Settings button "Remove Sealdrive from Finder".
- Upgrade from the NFS build: on first launch of the new build, the app
  unmounts any `~/Sealdrive` NFS mount, removes the empty folder, then
  continues at onboarding step 4. Data in Drive is unchanged; nothing is
  re-uploaded.

## 7. Feature parity checklist

Every row must pass before release.

| Feature (README) | After the change |
|---|---|
| Encrypted drive in Finder, encrypted names | Finder location via File Provider |
| Zero bytes on disk until opened | Native dataless files |
| Streaming of big files | Partial content fetching |
| Upload in background, pause and resume, time left | Engine upload gate, unchanged |
| Drop files on the menu bar icon | Unchanged, writes through `/fp` |
| Recently Deleted, 30 days | Drive bin, plus Finder Trash container |
| Versions: restore or save a copy | Unchanged, signals enumerator |
| Offline folders | System Keep Downloaded / pin |
| Quick search ⌃⌥O | Unchanged, opens in Finder location |
| Second Mac with password, recovery key | Unchanged |
| Open at login | Unchanged |

## 8. Engine API additions

All under the existing listener, same bearer token. JSON unless noted.

| Method and path | Purpose |
|---|---|
| `GET /fp/item?id=` | One item |
| `GET /fp/children?id=&page=` | Page of a container |
| `GET /fp/changes?anchor=` | Changes since anchor, new anchor, `moreComing` |
| `GET /fp/anchor` | Current anchor |
| `GET /fp/content?id=&version=` (+`Range`) | Decrypted bytes, streamed |
| `PUT /fp/content?parent=&name=` / `?id=&base=` | Upload body, returns item |
| `POST /fp/item` | Create folder, rename, move, change attributes |
| `POST /fp/delete?id=&base=` | Move to Drive bin |
| `POST /fp/pin?id=&keep=` | Keep Downloaded state |

Removed: `/drive/connect` mount options, `/drive/eject` (replaced by domain
disconnect), mount point settings.

## 9. Code changes by area

| Area | Change |
|---|---|
| `engine/internal/mount`, `engine/third_party/go-nfs` | Delete |
| `engine/internal/fp` (new) | Item store, change journal, `/fp/*` handlers |
| `engine/internal/storage` | Staging-only cache settings, Drive file ID lookup |
| `engine/internal/engine` | Wire `/fp/*`, write `fp-endpoint.json`, drop pin loop and mount |
| `app/Sources/SealdriveFileProvider` (new target) | Extension: enumerators, fetch, partial fetch, create/modify/delete, engine client |
| `app/Sources/Sealdrive` | Domain management, consent screen, signal enumerator on engine events, settings changes, Finder opening |
| `app/Package.swift` → XcodeGen `project.yml` | App extensions need an Xcode target; move the build to XcodeGen (as in the spike) |
| `scripts/build-app.sh` | Build with `xcodebuild`, ad-hoc sign app and appex, embed engine |
| `docs/` | Rewrite security.md, install.md (consent step), README features and "How it works" |

## 10. Execution plan

Each phase ends with its exit check passing. No phase starts before the
previous one passes.

### Phase 0: remaining spikes (1 session)

Extend `FPSpike`:
1. Partial content fetching with a 500 MB file: QuickTime starts playing
   before the whole file is fetched.
2. Upload path: extension streams a created file to a local HTTP server.
3. Keep Downloaded: which API pins an item on macOS 13, 14, 15 and 26.
4. App detects whether the domain is enabled (for the consent screen).
5. Item store choice: bbolt vs SQLite (pure Go, no cgo).

Exit: a short results table added to section 3.

### Phase 1: engine item store and read API (2 sessions)

Item store, IDs, versions, `/fp/item`, `/fp/children`, `/fp/content`
(+Range), `/fp/anchor`, `/fp/changes` with remote polling. Go tests with the
local-folder backend, same as the existing tests.

Exit: `scripts/test.sh` green; tests cover pagination, rename keeps ID, a
remote change appears in `/fp/changes`, Range reads match file bytes.

### Phase 2: extension, read-only (2 sessions)

New XcodeGen project with app and extension targets; extension enumerates,
fetches, partially fetches; app adds domain and consent screen.

Exit (manual, real Google account): Finder shows all files at zero bytes,
opening a document and a large video works, Remove Download frees space
(Get Info confirms), a file added from another Mac appears within 60 s.

### Phase 3: writes (2 sessions)

Create, modify, rename, move, delete, folders, conflicts, Trash container,
upload pause/resume.

Exit: save from TextEdit, Pages and Preview; drag in a folder of 1,000 small
files; rename and move in Finder; delete and restore from Recently Deleted;
edit the same file on two Macs and get a conflicted copy; pause uploads and
resume.

### Phase 4: parity and app UI (2 sessions)

Keep Downloaded, Free up space, quick search to Finder, versions, menu bar
drop, upgrade path from NFS build, UI polish pass.

Exit: every row in section 7 passes; upgrading the NFS build on this Mac
keeps all files and shows them in Finder.

### Phase 5: remove NFS, docs, release (1 session)

Delete `internal/mount` and `third_party/go-nfs`, remove settings and APIs,
rewrite docs, update the website's feature list, publish a GitHub release
with the DMG.

Exit: `go build` and `scripts/test.sh` green with NFS code gone; fresh
install on a second Mac account from the DMG works end to end following
only `docs/install.md`.

## 11. Acceptance criteria (release)

1. Fresh install, unsigned DMG: `xattr` step, sign-in, password, consent,
   files visible in Finder, in under 5 minutes following the docs.
2. 10,000-file drive: Finder shows the root in under 3 s after the first
   full enumeration; enumeration itself finishes in under 2 minutes.
3. Online-only files use 0 bytes (`du` on the CloudStorage folder near 0
   for a drive with nothing opened).
4. A 2 GB video starts playing in under 5 s on a 50 Mbit/s connection.
5. No data loss across: engine crash mid-upload, Mac sleep mid-upload, two
   Macs editing the same file, sign-out and sign-in.
6. Every row in section 7 passes.
7. Google sees only encrypted names and contents (existing tests keep
   passing).

## 12. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| A future macOS update blocks ad-hoc File Provider extensions | Drive stops appearing | Keep the engine API independent of the extension; notarize when an Apple account is available |
| Users miss the System Settings consent step | "Sealdrive doesn't work" | Blocking onboarding screen with live status; Settings shows status |
| Partial fetching unsupported by some apps | Large files download fully | Accept; full fetch still works |
| Item ID mismatch across Macs after offline renames | Duplicates | Match on Drive file ID; conflict copies instead of loss |
| Engine not running while Finder is open | Files unavailable | `serverUnreachable` error, Open at login on by default |
| Two caches (CloudStorage + staging) use double space | Disk use | Staging deleted as soon as handed off |

## 13. Open questions

1. Minimum macOS version: stay at 13, or move to 15 for `userInfo` and newer
   pin APIs? Decide after phase 0.
2. Keep the in-app Files tab, or slim it down to search, versions and
   Recently Deleted now that Finder does browsing?
3. Website download: GitHub Releases only, or also the custom domain once
   bought?
