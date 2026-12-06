import CryptoKit
import Darwin
import Foundation

// Read-only Save Backup Archive Browser & SHA-256 Integrity Verifier.
// Inspects DirectMetal .dmsaves.tar.gz / .tar.gz archives without touching any live Wine prefix.

struct SaveBackupArchiveEntry: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let archivePath: String
    let fileName: String
    let archiveBytes: UInt64
    let modifiedAt: Date?
    let prefixName: String?
    let exportedUtc: String?
    let fileCount: Int?
    let totalPayloadBytes: UInt64?
    let manifestValid: Bool
    let errorMessage: String?
}

struct SaveBackupVerificationReport: Codable, Equatable, Sendable {
    let archivePath: String
    let manifest: SaveBackupManifest?
    let archiveBytes: UInt64
    let isValid: Bool
    let verifiedFileCount: Int
    let checkedHashes: Bool
    let issues: [String]
}

enum SaveBackupInspector {
    static let maxManifestBytes: Int = 4 * 1024 * 1024
    private static let maxStderrBytes: Int = 64 * 1024

    static var defaultBackupsDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("DirectMetal/SaveBackups", isDirectory: true)
    }

    // MARK: - Manifest Reading (Zero-Disk Streaming)

    /// Streams `save_manifest.json` directly into memory via `/usr/bin/tar -xOzf` (capped at 4 MiB),
    /// decodes `SaveBackupManifest`, and validates schema, file count, uniqueness, and path safety.
    static func readManifest(from archiveURL: URL) throws -> SaveBackupManifest {
        let standardized = archiveURL.standardizedFileURL
        _ = try regularArchiveStat(at: standardized)
        let manifest = try extractAndDecodeManifest(from: standardized)
        if let firstError = validateManifest(manifest).first { throw firstError }
        return manifest
    }

    // MARK: - Archive Discovery & Listing

    /// Scans `directory` for regular non-symlink `*.dmsaves.tar.gz` and `*.tar.gz` archives
    /// (skipping hidden files), reads each manifest without throwing, filters by `prefixFilter`,
    /// and sorts newest first (`exportedUtc` / `modifiedAt` descending, then `fileName`).
    static func listBackups(
        in directory: URL = defaultBackupsDirectory,
        prefixFilter: String? = nil
    ) -> [SaveBackupArchiveEntry] {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory.standardizedFileURL, includingPropertiesForKeys: nil, options: []
        ) else { return [] }

        let trimmed = prefixFilter?.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeFilter = (trimmed?.isEmpty == false) ? trimmed : nil
        var entries: [SaveBackupArchiveEntry] = []

        for rawURL in children {
            let fileURL = rawURL.standardizedFileURL
            let fileName = fileURL.lastPathComponent
            let lower = fileName.lowercased()
            guard !fileName.hasPrefix("."),
                  lower.hasSuffix(".dmsaves.tar.gz") || lower.hasSuffix(".tar.gz") else { continue }

            var st = stat()
            guard lstat(fileURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }

            let archiveBytes: UInt64 = st.st_size > 0 ? UInt64(st.st_size) : 0
            let modifiedAt = Date(
                timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)
                    + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
            )
            var manifest: SaveBackupManifest?
            var errorMessage: String?
            do { manifest = try readManifest(from: fileURL) } catch { errorMessage = errorDescription(error) }

            let path = fileURL.path
            let entry = SaveBackupArchiveEntry(
                id: path, archivePath: path, fileName: fileName, archiveBytes: archiveBytes,
                modifiedAt: modifiedAt, prefixName: manifest?.prefixName, exportedUtc: manifest?.exportedUtc,
                fileCount: manifest?.fileCount, totalPayloadBytes: manifest?.totalBytes,
                manifestValid: manifest != nil, errorMessage: errorMessage
            )
            if let filter = activeFilter, !matchesPrefixFilter(entry, filter: filter) { continue }
            entries.append(entry)
        }
        return entries.sorted(by: isNewerEntry)
    }

    // MARK: - Archive Verification

    /// Non-throwing archive verification without touching any live Wine prefix.
    /// When `verifyChecksums` is true, extracts into a fresh temporary staging directory (always cleaned up)
    /// and validates manifest, path safety, regular non-symlink payload files, sizes, and CryptoKit SHA-256 digests.
    static func verifyArchive(at archiveURL: URL, verifyChecksums: Bool = true) -> SaveBackupVerificationReport {
        let standardized = archiveURL.standardizedFileURL
        let archivePath = standardized.path

        let archiveBytes: UInt64
        do {
            let st = try regularArchiveStat(at: standardized)
            archiveBytes = st.st_size > 0 ? UInt64(st.st_size) : 0
        } catch {
            return makeReport(archivePath, bytes: 0, checkedHashes: verifyChecksums, issues: [errorDescription(error)])
        }

        if !verifyChecksums {
            do {
                let manifest = try extractAndDecodeManifest(from: standardized)
                return makeReport(archivePath, manifest: manifest, bytes: archiveBytes,
                                  checkedHashes: false, issues: validateManifest(manifest).map(\.description))
            } catch {
                return makeReport(archivePath, bytes: archiveBytes, checkedHashes: false, issues: [errorDescription(error)])
            }
        }

        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("dm_save_verify_\(UUID().uuidString)", isDirectory: true)
        let extractDir = staging.appendingPathComponent("extracted", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }

        let manifest: SaveBackupManifest
        do {
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            _ = try runTar(["-xzf", archivePath, "-C", extractDir.path], stdoutLimit: nil)
            let manifestURL = extractDir.appendingPathComponent(SaveBackupManager.manifestFileName)
            var mStat = stat()
            guard lstat(manifestURL.path, &mStat) == 0, (mStat.st_mode & S_IFMT) == S_IFREG else {
                throw SaveBackupError.invalidManifest("Missing or non-regular \(SaveBackupManager.manifestFileName) in archive")
            }
            if mStat.st_size > maxManifestBytes {
                throw SaveBackupError.invalidManifest("\(SaveBackupManager.manifestFileName) exceeds maximum size of \(formatBytes(UInt64(maxManifestBytes)))")
            }
            manifest = try decodeManifest(from: try Data(contentsOf: manifestURL))
        } catch {
            return makeReport(archivePath, bytes: archiveBytes, checkedHashes: true, issues: [errorDescription(error)])
        }

        var issues = validateManifest(manifest).map(\.description)
        let payloadDir = extractDir.appendingPathComponent(SaveBackupManager.payloadDirectoryName, isDirectory: true)
        var pStat = stat()
        guard lstat(payloadDir.path, &pStat) == 0, (pStat.st_mode & S_IFMT) == S_IFDIR else {
            issues.append("Archive is missing regular '\(SaveBackupManager.payloadDirectoryName)/' payload directory")
            return makeReport(archivePath, manifest: manifest, bytes: archiveBytes, checkedHashes: true, issues: issues)
        }

        let canonicalRoot = payloadDir.resolvingSymlinksInPath().path
        var seen: Set<String> = []
        var verifiedCount = 0

        for record in manifest.files {
            guard SaveBackupManager.isSafeRelativePath(record.relativePath),
                  seen.insert(record.relativePath).inserted else { continue }
            do {
                let (fileURL, actualSize) = try validateExtractedRegularFile(
                    relativePath: record.relativePath, under: payloadDir, canonicalPayloadRoot: canonicalRoot
                )
                guard actualSize == record.sizeBytes else {
                    issues.append("File size mismatch for \(record.relativePath): expected \(record.sizeBytes) bytes, got \(actualSize) bytes")
                    continue
                }
                let actualHash = try sha256Hex(fileAt: fileURL)
                if actualHash.caseInsensitiveCompare(record.sha256) == .orderedSame {
                    verifiedCount += 1
                } else {
                    issues.append("SHA-256 mismatch for \(record.relativePath): expected \(record.sha256), got \(actualHash)")
                }
            } catch {
                issues.append(errorDescription(error))
            }
        }

        return makeReport(archivePath, manifest: manifest, bytes: archiveBytes,
                          verifiedFileCount: verifiedCount, checkedHashes: true, issues: issues)
    }

    // MARK: - Text Formatters

    static func formatListText(_ entries: [SaveBackupArchiveEntry], home: String = NSHomeDirectory()) -> String {
        let redact: (String) -> String = { LaunchDiagnostics.redactHome($0, home: home) }
        var lines = ["DirectMetal Save Backup Archives (\(entries.count))", ""]
        guard !entries.isEmpty else { return (lines + ["No save backup archives found."]).joined(separator: "\n") + "\n" }

        for (index, entry) in entries.enumerated() {
            var meta = ["prefix: \(entry.prefixName ?? "unknown")", "archive: \(formatBytes(entry.archiveBytes))"]
            if let count = entry.fileCount {
                let payload = entry.totalPayloadBytes.map { ", \(formatBytes($0)) payload" } ?? ""
                meta.append("\(count) \(count == 1 ? "file" : "files")\(payload)")
            }
            if let exported = entry.exportedUtc, !exported.isEmpty { meta.append("exported: \(exported)") }
            else if let mod = entry.modifiedAt { meta.append("modified: \(ISO8601DateFormatter().string(from: mod))") }
            lines.append("  \(index + 1). [\(entry.manifestValid ? "VALID" : "INVALID")] \(entry.fileName)")
            lines.append("     \(meta.joined(separator: " | "))")
            lines.append("     Path: \(redact(entry.archivePath))")
            if let err = entry.errorMessage, !err.isEmpty { lines.append("     Error: \(redact(err))") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func formatVerificationText(_ report: SaveBackupVerificationReport, home: String = NSHomeDirectory()) -> String {
        let redact: (String) -> String = { LaunchDiagnostics.redactHome($0, home: home) }
        let noun = report.issues.count == 1 ? "issue" : "issues"
        var rows: [(String, String)] = [
            ("Status", report.isValid ? "VALID" : "INVALID (\(report.issues.count) \(noun) detected)"),
            ("Archive", "\(redact(report.archivePath)) (\(formatBytes(report.archiveBytes)))"),
            ("Checksums", report.checkedHashes ? "verified (SHA-256)" : "skipped (manifest only)"),
        ]
        if let m = report.manifest {
            let files = report.checkedHashes
                ? "\(report.verifiedFileCount)/\(m.fileCount) verified (\(formatBytes(m.totalBytes)) payload)"
                : "\(m.fileCount) declared (\(formatBytes(m.totalBytes)) payload)"
            rows.append(contentsOf: [("Prefix", m.prefixName), ("Exported", m.exportedUtc), ("Files", files)])
        }

        let labelWidth = (rows.map { $0.0.count }.max() ?? 0) + 2
        var lines = ["DirectMetal Save Backup Verification"]
        lines.append(contentsOf: rows.map { "  \(($0.0 + ":").padding(toLength: labelWidth, withPad: " ", startingAt: 0))\($0.1)" })
        lines.append("")
        if report.issues.isEmpty {
            lines.append("No integrity issues detected.")
        } else {
            lines.append("[Issues (\(report.issues.count))]")
            lines.append(contentsOf: report.issues.enumerated().map { "  \($0.offset + 1). \(redact($0.element))" })
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Internal Helpers

    private final class DataBox: @unchecked Sendable { var data = Data() }

    private static func makeReport(
        _ archivePath: String, manifest: SaveBackupManifest? = nil, bytes: UInt64,
        verifiedFileCount: Int = 0, checkedHashes: Bool, issues: [String]
    ) -> SaveBackupVerificationReport {
        SaveBackupVerificationReport(
            archivePath: archivePath, manifest: manifest, archiveBytes: bytes,
            isValid: issues.isEmpty, verifiedFileCount: verifiedFileCount,
            checkedHashes: checkedHashes, issues: issues
        )
    }

    private static func matchesPrefixFilter(_ entry: SaveBackupArchiveEntry, filter: String) -> Bool {
        let lowerFilter = filter.lowercased()
        if let prefix = entry.prefixName, prefix.lowercased() == lowerFilter { return true }
        let lowerName = entry.fileName.lowercased()
        let stem = lowerName.hasSuffix(".dmsaves.tar.gz") ? String(lowerName.dropLast(".dmsaves.tar.gz".count))
            : (lowerName.hasSuffix(".tar.gz") ? String(lowerName.dropLast(".tar.gz".count)) : lowerName)
        if stem == lowerFilter || ["-", "_", ".", " "].contains(where: { stem.hasPrefix(lowerFilter + $0) }) { return true }
        return entry.prefixName == nil && stem.hasPrefix(lowerFilter)
    }

    private static func isNewerEntry(_ lhs: SaveBackupArchiveEntry, _ rhs: SaveBackupArchiveEntry) -> Bool {
        let lhsDate = parseISO8601(lhs.exportedUtc) ?? lhs.modifiedAt ?? .distantPast
        let rhsDate = parseISO8601(rhs.exportedUtc) ?? rhs.modifiedAt ?? .distantPast
        if lhsDate != rhsDate { return lhsDate > rhsDate }
        let lhsMod = lhs.modifiedAt ?? .distantPast, rhsMod = rhs.modifiedAt ?? .distantPast
        if lhsMod != rhsMod { return lhsMod > rhsMod }
        let cmp = lhs.fileName.localizedCaseInsensitiveCompare(rhs.fileName)
        return cmp != .orderedSame ? cmp == .orderedAscending : lhs.archivePath < rhs.archivePath
    }

    private static func parseISO8601(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: value) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: value)
    }

    private static func extractAndDecodeManifest(from archiveURL: URL) throws -> SaveBackupManifest {
        let data = try runTar(["-xOzf", archiveURL.path, SaveBackupManager.manifestFileName], stdoutLimit: maxManifestBytes)
        guard !data.isEmpty else {
            throw SaveBackupError.invalidManifest("Missing or empty \(SaveBackupManager.manifestFileName) in archive \(archiveURL.lastPathComponent)")
        }
        return try decodeManifest(from: data)
    }

    private static func decodeManifest(from data: Data) throws -> SaveBackupManifest {
        do { return try JSONDecoder().decode(SaveBackupManifest.self, from: data) } catch {
            throw SaveBackupError.invalidManifest("Failed to decode \(SaveBackupManager.manifestFileName): \(error)")
        }
    }

    private static func validateManifest(_ manifest: SaveBackupManifest) -> [SaveBackupError] {
        var errors: [SaveBackupError] = []
        if manifest.schema != SaveBackupManifest.currentSchema {
            errors.append(.invalidManifest("Unsupported save backup schema '\(manifest.schema)'; expected '\(SaveBackupManifest.currentSchema)'"))
        }
        if manifest.fileCount != manifest.files.count {
            errors.append(.invalidManifest("Manifest fileCount (\(manifest.fileCount)) does not match files array count (\(manifest.files.count))"))
        }
        var seen: Set<String> = []
        for record in manifest.files {
            if !SaveBackupManager.isSafeRelativePath(record.relativePath) {
                errors.append(.unsafePath("Unsafe relative path in manifest: '\(record.relativePath)'"))
            } else if !seen.insert(record.relativePath).inserted {
                errors.append(.invalidManifest("Duplicate relative path in manifest: '\(record.relativePath)'"))
            }
        }
        return errors
    }

    private static func regularArchiveStat(at url: URL) throws -> stat {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            let err = errno
            if err == ENOENT { throw SaveBackupError.archiveFailed("Save backup archive not found: \(url.path)") }
            throw SaveBackupError.archiveFailed("Unable to inspect archive \(url.path): \(String(cString: strerror(err)))")
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK { throw SaveBackupError.unsafePath("Refused to inspect symlink archive: \(url.path)") }
        guard kind == S_IFREG else { throw SaveBackupError.archiveFailed("Save backup archive is not a regular file: \(url.path)") }
        return st
    }

    private static func runTar(_ args: [String], stdoutLimit: Int?) throws -> Data {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["COPYFILE_DISABLE"] = "1"
        proc.environment = env

        let outPipe = stdoutLimit != nil ? Pipe() : nil
        let errPipe = Pipe()
        proc.standardOutput = outPipe ?? FileHandle.nullDevice
        proc.standardError = errPipe
        do { try proc.run() } catch { throw SaveBackupError.archiveFailed("Failed to launch /usr/bin/tar: \(error)") }

        let errBox = DataBox()
        let errGroup = DispatchGroup()
        let errFD = errPipe.fileHandleForReading.fileDescriptor
        errGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            var buf = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = buf.withUnsafeMutableBytes { Darwin.read(errFD, $0.baseAddress, $0.count) }
                if n > 0 {
                    let rem = maxStderrBytes - errBox.data.count
                    if rem > 0 { errBox.data.append(contentsOf: buf[0..<min(n, rem)]) }
                } else if n == 0 || errno != EINTR { break }
            }
            errGroup.leave()
        }

        var outData = Data(), exceededLimit = false
        if let outPipe, let limit = stdoutLimit {
            let outFD = outPipe.fileHandleForReading.fileDescriptor
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = buf.withUnsafeMutableBytes { Darwin.read(outFD, $0.baseAddress, $0.count) }
                if n > 0 {
                    if outData.count + n > limit { exceededLimit = true; proc.terminate(); break }
                    outData.append(contentsOf: buf[0..<n])
                } else if n == 0 || errno != EINTR { break }
            }
            try? outPipe.fileHandleForReading.close()
        }

        errGroup.wait()
        proc.waitUntilExit()
        if exceededLimit, let limit = stdoutLimit {
            throw SaveBackupError.invalidManifest("\(SaveBackupManager.manifestFileName) exceeds maximum allowed size of \(formatBytes(UInt64(limit)))")
        }
        if proc.terminationStatus != 0 {
            let errText = String(data: errBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw SaveBackupError.archiveFailed(errText.isEmpty ? "tar exited with status \(proc.terminationStatus)" : errText)
        }
        return outData
    }

    private static func validateExtractedRegularFile(
        relativePath: String, under payloadDir: URL, canonicalPayloadRoot: String
    ) throws -> (url: URL, sizeBytes: UInt64) {
        let components = relativePath.split(separator: "/").map(String.init)
        var current = payloadDir, lastStat = stat()
        for (index, component) in components.enumerated() {
            let isLast = (index == components.count - 1)
            current = current.appendingPathComponent(component, isDirectory: !isLast)
            var st = stat()
            guard lstat(current.path, &st) == 0 else {
                if errno == ENOENT { throw SaveBackupError.checksumMismatch("Missing file listed in manifest: \(relativePath)") }
                throw SaveBackupError.archiveFailed("Unable to inspect extracted path '\(relativePath)': \(String(cString: strerror(errno)))")
            }
            let kind = st.st_mode & S_IFMT
            if kind == S_IFLNK { throw SaveBackupError.unsafePath("Extracted path contains a symlink: '\(relativePath)'") }
            if isLast {
                guard kind == S_IFREG else { throw SaveBackupError.unsafePath("Extracted entry is not a regular file: '\(relativePath)'") }
                lastStat = st
            } else {
                guard kind == S_IFDIR else { throw SaveBackupError.unsafePath("Extracted parent component is not a directory: '\(relativePath)'") }
            }
        }
        guard current.resolvingSymlinksInPath().path.hasPrefix(canonicalPayloadRoot + "/") else {
            throw SaveBackupError.unsafePath("Extracted file escapes archive payload root: '\(relativePath)'")
        }
        return (current, lastStat.st_size > 0 ? UInt64(lastStat.st_size) : 0)
    }

    private static func sha256Hex(fileAt url: URL) throws -> String {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            let err = errno
            if err == ELOOP { throw SaveBackupError.unsafePath("Refused to hash symlink: \(url.path)") }
            throw SaveBackupError.archiveFailed("Unable to open file for SHA-256 hashing (\(url.path)): \(String(cString: strerror(err)))")
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            throw SaveBackupError.unsafePath("Refused to hash non-regular file: \(url.path)")
        }
        var hasher = SHA256(), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n > 0 { buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(start: $0.baseAddress, count: n)) } }
            else if n == 0 { break }
            else if errno != EINTR { throw SaveBackupError.archiveFailed("Read error while hashing \(url.path): \(String(cString: strerror(errno)))") }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func errorDescription(_ error: Error) -> String {
        (error as? SaveBackupError)?.description ?? error.localizedDescription
    }

    private static func formatBytes(_ bytes: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes), idx = 0
        while value >= 1024.0 && idx < units.count - 1 { value /= 1024.0; idx += 1 }
        return idx == 0 ? "\(bytes) B" : String(format: "%.1f %@", value, units[idx])
    }
}
