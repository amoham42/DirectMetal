import Darwin
import Foundation

// Fast, atomic APFS Copy-on-Write (`clonefile(2)`) Wine prefix duplication.
// Clones into a sibling staging directory under `prefixRoot`, updates `directmetal_prefix.json`
// without mutating the source prefix, and atomically moves or swaps the clone into place.

enum PrefixCloneError: Error, LocalizedError, Equatable, Sendable {
    case invalidPrefixName(String)
    case sourceNotFound(String)
    case destinationAlreadyExists(String)
    case samePrefix(String)
    case sourceActiveWineserver(String)
    case cloneFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPrefixName(let detail):
            return "Invalid prefix name: \(detail)"
        case .sourceNotFound(let detail):
            return "Source prefix not found: \(LaunchDiagnostics.redactHome(detail))"
        case .destinationAlreadyExists(let detail):
            return "Destination prefix already exists: \(LaunchDiagnostics.redactHome(detail))"
        case .samePrefix(let detail):
            return "Source and destination refer to the same prefix: \(detail)"
        case .sourceActiveWineserver(let detail):
            return "Source prefix has an active wineserver: \(detail)"
        case .cloneFailed(let detail):
            return "Prefix clone failed: \(LaunchDiagnostics.redactHome(detail))"
        }
    }
}

struct PrefixCloneResult: Codable, Equatable, Sendable {
    let sourceName: String
    let destinationName: String
    let destinationPath: String
    let cloneMs: Double
    let usedAPFSClonefile: Bool
    let fileCount: Int
    let logicalBytes: UInt64
    let dryRun: Bool
}

enum PrefixCloneManager {
    static let maxPrefixNameLength = 80
    static let metadataFileName = "directmetal_prefix.json"
    private static let protectedDefaultName = "default"

    /// Validates and trims a Wine prefix name.
    /// Rejects empty, whitespace-only, `.`, `..`, leading `.`, `/`, `\`, NUL/control characters, or length > 80.
    static func validatePrefixName(_ name: String) throws -> String {
        if name.unicodeScalars.contains("\0") {
            throw PrefixCloneError.invalidPrefixName("Prefix name must not contain NUL bytes.")
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PrefixCloneError.invalidPrefixName("Prefix name must not be empty or whitespace-only.")
        }
        guard trimmed.count <= maxPrefixNameLength else {
            throw PrefixCloneError.invalidPrefixName("Prefix name exceeds \(maxPrefixNameLength) characters (got \(trimmed.count)).")
        }
        guard trimmed != ".", trimmed != ".." else {
            throw PrefixCloneError.invalidPrefixName("Prefix name '\(trimmed)' is reserved.")
        }
        guard !trimmed.hasPrefix(".") else {
            throw PrefixCloneError.invalidPrefixName("Prefix name '\(trimmed)' must not start with '.'.")
        }
        guard !trimmed.contains("/"), !trimmed.contains("\\") else {
            throw PrefixCloneError.invalidPrefixName("Prefix name '\(trimmed)' must not contain path separators ('/' or '\\').")
        }
        guard !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw PrefixCloneError.invalidPrefixName("Prefix name must not contain control characters.")
        }
        return trimmed
    }

    /// Clones an existing managed Wine prefix via APFS Copy-on-Write (`clonefile(2)`),
    /// falling back to `FileManager.copyItem` only when `clonefile` returns `ENOTSUP` or `EXDEV`.
    @discardableResult
    static func clonePrefix(
        from sourceName: String,
        to destinationName: String,
        overwrite: Bool = false,
        dryRun: Bool = false,
        prefixManager: PrefixManager = PrefixManager()
    ) throws -> PrefixCloneResult {
        let srcName = try validatePrefixName(sourceName)
        let dstName = try validatePrefixName(destinationName)

        if srcName.lowercased() == dstName.lowercased() || srcName.caseInsensitiveCompare(dstName) == .orderedSame {
            throw PrefixCloneError.samePrefix("'\(srcName)' and '\(dstName)' resolve to the same prefix on APFS.")
        }

        let sourceURL = prefixManager.prefixURL(named: srcName)
        let destinationURL = prefixManager.prefixURL(named: dstName)
        try verifyRealDirectory(at: sourceURL, prefixName: srcName)

        if let pid = WineserverPool.runningPID(prefixURL: sourceURL) {
            throw PrefixCloneError.sourceActiveWineserver(
                "Prefix '\(srcName)' is in use by wineserver PID \(pid). Stop the game or wineserver before cloning."
            )
        }

        let destinationExists = try validateDestinationState(at: destinationURL, destinationName: dstName, overwrite: overwrite)

        if dryRun {
            let stats = computeTreeStats(at: sourceURL)
            return PrefixCloneResult(
                sourceName: srcName,
                destinationName: dstName,
                destinationPath: destinationURL.path,
                cloneMs: 0.0,
                usedAPFSClonefile: false,
                fileCount: stats.fileCount,
                logicalBytes: stats.logicalBytes,
                dryRun: true
            )
        }

        let fm = FileManager.default
        let stagingURL = prefixManager.prefixRoot.appendingPathComponent(
            ".dm-clone-staging-\(UUID().uuidString.lowercased()).tmp",
            isDirectory: true
        )
        var stagingDone = false
        defer {
            if !stagingDone { try? fm.removeItem(at: stagingURL) }
        }

        let (cloneMs, usedAPFS) = try cloneDirectoryTree(from: sourceURL, to: stagingURL, fileManager: fm)
        try updateClonedMetadata(in: stagingURL, sourceName: srcName, sourceURL: sourceURL, cloneMs: cloneMs)
        let stats = computeTreeStats(at: stagingURL)

        try commitStagingDirectory(
            stagingURL: stagingURL,
            destinationURL: destinationURL,
            destinationName: dstName,
            destinationExisted: destinationExists,
            overwrite: overwrite,
            fileManager: fm
        )
        stagingDone = true

        return PrefixCloneResult(
            sourceName: srcName,
            destinationName: dstName,
            destinationPath: destinationURL.path,
            cloneMs: cloneMs,
            usedAPFSClonefile: usedAPFS,
            fileCount: stats.fileCount,
            logicalBytes: stats.logicalBytes,
            dryRun: false
        )
    }

    static func formatText(_ result: PrefixCloneResult, home: String = NSHomeDirectory()) -> String {
        let r: (String) -> String = { LaunchDiagnostics.redactHome($0, home: home) }
        let mode = result.dryRun
            ? "dry-run (no files written)"
            : (result.usedAPFSClonefile ? "APFS clonefile (CoW)" : "standard copy fallback")
        let timeText = result.dryRun ? "— (dry-run)" : String(format: "%.2f ms", result.cloneMs)
        let rows: [(String, String)] = [
            ("Source", r(result.sourceName)),
            ("Destination", r(result.destinationName)),
            ("Path", r(result.destinationPath)),
            ("Mode", mode),
            ("Clone Time", timeText),
            ("Files", "\(result.fileCount)"),
            ("Logical Size", formatBytes(result.logicalBytes)),
        ]
        let labelWidth = max((rows.map { $0.0.count }.max() ?? 0) + 2, 16)
        var lines = ["DirectMetal Prefix Clone\(result.dryRun ? " (Dry Run)" : "") — \(r(result.sourceName)) → \(r(result.destinationName))"]
        for (label, value) in rows {
            lines.append("  \((label + ":").padding(toLength: labelWidth, withPad: " ", startingAt: 0))\(value)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Private Helpers

    private static func verifyRealDirectory(at url: URL, prefixName: String) throws {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            let err = errno
            if err == ENOENT || err == ENOTDIR {
                throw PrefixCloneError.sourceNotFound("Prefix '\(prefixName)' does not exist at \(url.path).")
            }
            throw PrefixCloneError.cloneFailed("Cannot inspect '\(prefixName)' at \(url.path): \(String(cString: strerror(err)))")
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK {
            throw PrefixCloneError.sourceNotFound("Source prefix '\(prefixName)' at \(url.path) is a symbolic link, not a directory.")
        }
        guard kind == S_IFDIR else {
            throw PrefixCloneError.sourceNotFound("Source prefix '\(prefixName)' at \(url.path) is not a directory.")
        }
    }

    private static func validateDestinationState(at url: URL, destinationName: String, overwrite: Bool) throws -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            let err = errno
            if err == ENOENT { return false }
            throw PrefixCloneError.cloneFailed("Cannot inspect destination '\(destinationName)' at \(url.path): \(String(cString: strerror(err)))")
        }
        if destinationName.lowercased() == protectedDefaultName {
            throw PrefixCloneError.destinationAlreadyExists("Refusing to overwrite protected prefix '\(protectedDefaultName)' at \(url.path).")
        }
        guard overwrite else {
            throw PrefixCloneError.destinationAlreadyExists("Prefix '\(destinationName)' already exists at \(url.path).")
        }
        if (st.st_mode & S_IFMT) == S_IFDIR, let pid = WineserverPool.runningPID(prefixURL: url) {
            throw PrefixCloneError.cloneFailed("Destination prefix '\(destinationName)' has an active wineserver (PID \(pid)); stop it before overwriting.")
        }
        return true
    }

    private static func cloneDirectoryTree(
        from src: URL,
        to staging: URL,
        fileManager: FileManager
    ) throws -> (cloneMs: Double, usedAPFSClonefile: Bool) {
        let startNs = DispatchTime.now().uptimeNanoseconds
        var usedAPFS = true
        if Darwin.clonefile(src.path, staging.path, UInt32(CLONE_NOFOLLOW)) != 0 {
            let err = errno
            guard err == ENOTSUP || err == EXDEV else {
                throw PrefixCloneError.cloneFailed("APFS clonefile(\(src.path) -> \(staging.path)) failed: \(String(cString: strerror(err)))")
            }
            usedAPFS = false
            do {
                try fileManager.copyItem(at: src, to: staging)
            } catch {
                throw PrefixCloneError.cloneFailed("Fallback copy (\(src.path) -> \(staging.path)) failed: \(error.localizedDescription)")
            }
        }
        return (Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0, usedAPFS)
    }

    private static func updateClonedMetadata(in stagingURL: URL, sourceName: String, sourceURL: URL, cloneMs: Double) throws {
        let metaURL = stagingURL.appendingPathComponent(metadataFileName)
        var dict: [String: Any] = [:]
        if let existing = try? Data(contentsOf: metaURL),
           let parsed = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] {
            dict = parsed
        }
        let nowUtc = ISO8601DateFormatter().string(from: Date())
        if (dict["created_utc"] as? String)?.isEmpty != false { dict["created_utc"] = nowUtc }
        if dict["base_prefix"] as? String == nil { dict["base_prefix"] = sourceURL.path }
        if dict["game_exe"] as? String == nil { dict["game_exe"] = "" }
        if (dict["dx_api"] as? String)?.isEmpty != false { dict["dx_api"] = "auto" }
        if dict["shader_cache_key"] as? String == nil { dict["shader_cache_key"] = "" }

        dict["cow_clone_ms"] = cloneMs.isFinite ? max(0.0, cloneMs) : 0.0
        dict["cloned_from"] = sourceName
        dict["updated_at_utc"] = nowUtc

        do {
            let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: metaURL, options: .atomic)
        } catch {
            throw PrefixCloneError.cloneFailed("Failed to write \(metadataFileName): \(error.localizedDescription)")
        }
    }

    private static func commitStagingDirectory(
        stagingURL: URL,
        destinationURL: URL,
        destinationName: String,
        destinationExisted: Bool,
        overwrite: Bool,
        fileManager: FileManager
    ) throws {
        if !destinationExisted {
            if renamex_np(stagingURL.path, destinationURL.path, UInt32(RENAME_EXCL)) == 0 { return }
            let err = errno
            if err == EEXIST {
                if destinationName.lowercased() == protectedDefaultName || !overwrite {
                    throw PrefixCloneError.destinationAlreadyExists("Prefix '\(destinationName)' already exists at \(destinationURL.path).")
                }
            } else if err == ENOTSUP || err == EINVAL {
                var st = stat()
                if lstat(destinationURL.path, &st) == 0 {
                    if destinationName.lowercased() == protectedDefaultName || !overwrite {
                        throw PrefixCloneError.destinationAlreadyExists("Prefix '\(destinationName)' already exists at \(destinationURL.path).")
                    }
                } else if rename(stagingURL.path, destinationURL.path) == 0 {
                    return
                } else {
                    throw PrefixCloneError.cloneFailed("Failed to move staged prefix to \(destinationURL.path): \(String(cString: strerror(errno)))")
                }
            } else {
                throw PrefixCloneError.cloneFailed("Failed to move staged prefix to \(destinationURL.path): \(String(cString: strerror(err)))")
            }
        }

        if renamex_np(stagingURL.path, destinationURL.path, UInt32(RENAME_SWAP)) == 0 {
            try? fileManager.removeItem(at: stagingURL)
            return
        }
        let swapErr = errno
        guard swapErr == ENOTSUP || swapErr == EINVAL else {
            throw PrefixCloneError.cloneFailed("Atomic swap into \(destinationURL.path) failed: \(String(cString: strerror(swapErr)))")
        }

        let backupURL = destinationURL.deletingLastPathComponent().appendingPathComponent(
            ".dm-clone-backup-\(UUID().uuidString.lowercased()).tmp",
            isDirectory: true
        )
        guard rename(destinationURL.path, backupURL.path) == 0 else {
            throw PrefixCloneError.cloneFailed("Failed to displace existing prefix at \(destinationURL.path): \(String(cString: strerror(errno)))")
        }
        guard rename(stagingURL.path, destinationURL.path) == 0 else {
            let err = errno
            _ = rename(backupURL.path, destinationURL.path)
            throw PrefixCloneError.cloneFailed("Failed to move staged prefix into \(destinationURL.path): \(String(cString: strerror(err)))")
        }
        try? fileManager.removeItem(at: backupURL)
    }

    private static func computeTreeStats(at url: URL) -> (fileCount: Int, logicalBytes: UInt64) {
        let fm = FileManager.default
        var files = 0
        var bytes: UInt64 = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: []) {
            for case let entryURL as URL in enumerator {
                let vals = try? entryURL.resourceValues(forKeys: Set(keys))
                if vals?.isSymbolicLink == true { continue }
                if vals?.isRegularFile == true {
                    files += 1
                    bytes &+= UInt64(max(0, vals?.fileSize ?? 0))
                }
            }
        }
        return (files, bytes)
    }

    private static func formatBytes(_ bytes: UInt64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kib = Double(bytes) / 1024.0
        if kib < 1024.0 { return String(format: "%.1f KiB", kib) }
        let mib = kib / 1024.0
        if mib < 1024.0 { return String(format: "%.1f MiB", mib) }
        return String(format: "%.2f GiB", mib / 1024.0)
    }
}
