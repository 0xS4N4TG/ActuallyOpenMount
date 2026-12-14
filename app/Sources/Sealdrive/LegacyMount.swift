import Foundation

/// Upgrading from the NFS build (PRD 6.10): the old build showed the drive
/// as a network mount at ~/Sealdrive (or a folder chosen in Settings). The
/// Finder location replaces it, so on launch unmount anything left there
/// and remove the folder if it is empty. Nothing in Drive changes.
enum LegacyMount {
    private static let oldMountPointKey = "mountPoint"
    private static let oldCacheSizeKey = "cacheSize"

    static func cleanUp() {
        let d = UserDefaults.standard
        var points = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Sealdrive").path]
        if let custom = d.string(forKey: oldMountPointKey), !custom.isEmpty, !points.contains(custom) {
            points.append(custom)
        }
        for p in points {
            if isNetworkMount(p) {
                unmount(p)
            }
            removeIfEmpty(p)
        }
        d.removeObject(forKey: oldMountPointKey)
        d.removeObject(forKey: oldCacheSizeKey)
    }

    /// True when path is the root of an NFS mount.
    static func isNetworkMount(_ path: String) -> Bool {
        var st = statfs()
        guard statfs(path, &st) == 0 else { return false }
        let type = withUnsafeBytes(of: &st.f_fstypename) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let on = withUnsafeBytes(of: &st.f_mntonname) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return type.hasPrefix("nfs") && (on as NSString).standardizingPath == (path as NSString).standardizingPath
    }

    private static func unmount(_ path: String) {
        for args in [["/sbin/umount", path], ["/sbin/umount", "-f", path], ["/usr/sbin/diskutil", "unmount", "force", path]] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: args[0])
            p.arguments = Array(args.dropFirst())
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
                p.waitUntilExit()
            } catch {
                continue
            }
            if !isNetworkMount(path) { return }
        }
    }

    /// Removes the folder only if nothing but Finder's own files is in it.
    private static func removeIfEmpty(_ path: String) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue, !isNetworkMount(path),
              let names = try? fm.contentsOfDirectory(atPath: path) else { return }
        guard names.allSatisfy({ $0 == ".DS_Store" || $0 == ".localized" }) else { return }
        try? fm.removeItem(atPath: path)
    }
}
