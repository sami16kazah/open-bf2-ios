import Foundation

/// Centralized sandbox paths and game-data validation helpers.
/// Game data lives in Documents/game so users can also drop files straight in via the iOS
/// Files app ("On My iPhone > OpenBF2 > game") or Finder File Sharing over USB-C.
enum GamePaths {
    static var documentsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var gameDir: URL {
        documentsDir.appendingPathComponent("game", isDirectory: true)
    }

    static var logFile: URL {
        documentsDir.appendingPathComponent("openbf2.log", isDirectory: false)
    }

    static var prevLogFile: URL {
        documentsDir.appendingPathComponent("openbf2.log.prev", isDirectory: false)
    }

    static var fxCacheDir: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("OpenBF2/FxNative", isDirectory: true)
    }

    static var profilesRoot: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("OpenBF2/Profiles", isDirectory: true)
    }

    static func ensureBaseDirs() {
        let fm = FileManager.default
        try? fm.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: fxCacheDir, withIntermediateDirectories: true)
    }

    /// True if Documents/game contains a usable Battlefield 2 installation (mods/bf2/Levels or archives).
    static func isGameDataReady(at root: URL = gameDir) -> Bool {
        let fm = FileManager.default
        let modsBf2 = root.appendingPathComponent("mods/bf2", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: modsBf2.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        let levels = modsBf2.appendingPathComponent("Levels", isDirectory: true)
        if fm.fileExists(atPath: levels.path, isDirectory: &isDir), isDir.boolValue {
            let items = (try? fm.contentsOfDirectory(atPath: levels.path)) ?? []
            return !items.isEmpty
        }
        return false
    }

    /// Finds the folder containing `mods/bf2` inside a user-picked folder (supports picking either
    /// the Battlefield 2 folder itself or the `mods` parent).
    static func locateGameRoot(inside picked: URL) -> URL? {
        if isGameDataReady(at: picked) { return picked }
        let fm = FileManager.default
        if let children = try? fm.contentsOfDirectory(at: picked, includingPropertiesForKeys: [.isDirectoryKey]) {
            for child in children {
                if isGameDataReady(at: child) { return child }
            }
        }
        return nil
    }

    static func installedModNames(at root: URL = gameDir) -> [String] {
        let modsDir = root.appendingPathComponent("mods", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: modsDir.path) else {
            return []
        }
        return names.filter { name in
            var isDir: ObjCBool = false
            let full = modsDir.appendingPathComponent(name)
            return !name.hasPrefix(".") &&
                   FileManager.default.fileExists(atPath: full.path, isDirectory: &isDir) &&
                   isDir.boolValue
        }.sorted()
    }

    static func installedMapCount(at root: URL = gameDir) -> Int {
        let levels = root.appendingPathComponent("mods/bf2/Levels", isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: levels.path) else {
            return 0
        }
        return items.filter { !$0.hasPrefix(".") }.count
    }

    /// Recursively copies a Battlefield 2 game folder into Documents/game while skipping Windows
    /// executables/DLLs that are unnecessary on iOS and reporting progress.
    static func importGameFolder(
        from sourceRoot: URL,
        to destRoot: URL = gameDir,
        progress: @escaping (_ filesCopied: Int, _ totalFiles: Int, _ currentFile: String) -> Void
    ) throws {
        let fm = FileManager.default
        let skipExts: Set<String> = ["exe", "dll", "pdb", "msi", "cab"]
        var files: [(URL, String)] = []

        if let enumerator = fm.enumerator(
            at: sourceRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let basePath = sourceRoot.standardizedFileURL.path
            for case let fileURL as URL in enumerator {
                let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
                guard vals?.isRegularFile == true else { continue }
                let ext = fileURL.pathExtension.lowercased()
                if skipExts.contains(ext) { continue }
                let fullPath = fileURL.standardizedFileURL.path
                guard fullPath.hasPrefix(basePath) else { continue }
                var rel = String(fullPath.dropFirst(basePath.count))
                if rel.hasPrefix("/") { rel.removeFirst() }
                files.append((fileURL, rel))
            }
        }

        try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
        let total = max(files.count, 1)
        for (idx, (src, rel)) in files.enumerated() {
            let dst = destRoot.appendingPathComponent(rel)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            try fm.copyItem(at: src, to: dst)
            if idx % 20 == 0 || idx == files.count - 1 {
                progress(idx + 1, total, rel)
            }
        }
    }
}
