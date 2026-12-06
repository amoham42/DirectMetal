import Foundation

// Read-only Game Executable Update & PE Drift Detector for DirectMetal.
// Audits registered `GameLibraryEntry` records against live Windows PE binaries on disk
// via `PEInspector.inspect(exePath:)`, detecting game patches (changed buildHash,
// architecture, graphics APIs, or upscaler plugins), missing binaries, and unreadable
// files, and selectively refreshes PE metadata without altering user settings.

// MARK: - Data model

enum ExecutableDriftStatus: String, Codable, Equatable, Sendable {
    case unchanged
    case updated
    case missing
    case unreadable

    /// Drifted items sort first (`missing`, `unreadable`, `updated`), then `unchanged`.
    fileprivate var sortRank: Int {
        switch self {
        case .missing: return 0
        case .unreadable: return 1
        case .updated: return 2
        case .unchanged: return 3
        }
    }
}

struct ExecutableDriftItem: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let exePath: String
    let status: ExecutableDriftStatus
    let previousBuildHash: String?
    let currentBuildHash: String?
    let addedAPIs: [String]
    let removedAPIs: [String]
    let addedUpscalers: [String]
    let architectureChanged: Bool
    let recommendation: String
}

struct ExecutableDriftReport: Codable, Equatable, Sendable {
    let scannedAtUtc: String
    let totalGames: Int
    let unchangedCount: Int
    let updatedCount: Int
    let missingCount: Int
    let unreadableCount: Int
    let items: [ExecutableDriftItem]

    var hasDrift: Bool { updatedCount + missingCount + unreadableCount > 0 }
}

// MARK: - Drift detector & metadata refresh

enum ExecutableDriftDetector {
    /// Performs a read-only PE drift audit across `library`.
    /// Results sort drifted items first (`missing`, `unreadable`, `updated`, then `unchanged`),
    /// then by title ascending within each status group.
    static func audit(library: [GameLibraryEntry]) -> ExecutableDriftReport {
        var items: [ExecutableDriftItem] = []
        items.reserveCapacity(library.count)

        var unchangedCount = 0
        var updatedCount = 0
        var missingCount = 0
        var unreadableCount = 0

        for entry in library {
            let item = auditEntry(entry)
            switch item.status {
            case .unchanged: unchangedCount += 1
            case .updated: updatedCount += 1
            case .missing: missingCount += 1
            case .unreadable: unreadableCount += 1
            }
            items.append(item)
        }

        items.sort { lhs, rhs in
            if lhs.status.sortRank != rhs.status.sortRank {
                return lhs.status.sortRank < rhs.status.sortRank
            }
            let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            if lhs.title != rhs.title { return lhs.title < rhs.title }
            return lhs.id < rhs.id
        }

        return ExecutableDriftReport(
            scannedAtUtc: utcTimestamp(),
            totalGames: library.count,
            unchangedCount: unchangedCount,
            updatedCount: updatedCount,
            missingCount: missingCount,
            unreadableCount: unreadableCount,
            items: items
        )
    }

    /// Re-inspects `.updated` entries from `report` via `PEInspector.inspect(exePath:)` and updates
    /// only their PE metadata (`architecture`, `detectedAPIs`, `detectedUpscalers`, `buildHash`),
    /// preserving all user settings, playtime, favorites, and `prefixName`.
    /// Returns the count of refreshed entries.
    @discardableResult
    static func applyRefresh(to library: inout [GameLibraryEntry], report: ExecutableDriftReport) -> Int {
        let updatedIDs = Set(report.items.lazy.filter { $0.status == .updated }.map(\.id))
        guard !updatedIDs.isEmpty else { return 0 }

        let fm = FileManager.default
        var refreshed = 0

        for idx in library.indices where updatedIDs.contains(library[idx].id) {
            let lookupPath = resolveLookupPath(library[idx].exePath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: lookupPath, isDirectory: &isDir),
                  !isDir.boolValue,
                  let profile = try? PEInspector.inspect(exePath: lookupPath)
            else { continue }
            library[idx].apply(profile: profile)
            refreshed += 1
        }

        return refreshed
    }

    // MARK: Formatters

    /// Formats a drift report as human-readable CLI text with home directory paths redacted.
    static func formatText(_ report: ExecutableDriftReport, home: String = NSHomeDirectory()) -> String {
        let normalizedHome = normalizeHome(home)
        let redact: (String) -> String = { LaunchDiagnostics.redactHome($0, home: normalizedHome) }

        var lines: [String] = [
            "DirectMetal Executable Drift Audit",
            "Scanned (UTC): \(report.scannedAtUtc)",
            "Summary:       \(report.totalGames) \(report.totalGames == 1 ? "game" : "games") — "
                + "\(report.updatedCount) updated, \(report.missingCount) missing, "
                + "\(report.unreadableCount) unreadable, \(report.unchangedCount) unchanged",
            "Status:        \(report.hasDrift ? "DRIFT DETECTED" : "ALL CLEAN")",
        ]

        if report.items.isEmpty {
            lines.append("")
            lines.append("No games registered in library.")
            return lines.joined(separator: "\n") + "\n"
        }

        for item in report.items {
            lines.append("")
            lines.append("[\(item.status.rawValue.uppercased())] \(redact(item.title)) (\(item.id))")
            lines.append("  Executable:     \(redact(item.exePath))")

            switch item.status {
            case .updated:
                lines.append("  Build Hash:     \(item.previousBuildHash ?? "<none>") -> \(item.currentBuildHash ?? "<none>")")
                let changes = formatChanges(item, includeBuildHash: false)
                if !changes.isEmpty { lines.append("  Changes:        \(changes)") }
            case .unchanged:
                if let hash = item.currentBuildHash { lines.append("  Build Hash:     \(hash)") }
            case .missing, .unreadable:
                if let prev = item.previousBuildHash { lines.append("  Recorded Hash:  \(prev)") }
            }

            lines.append("  Recommendation: \(redact(item.recommendation))")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    /// Formats a drift report as GitHub-flavored Markdown with home paths redacted
    /// and pipes/newlines escaped for table safety.
    static func formatMarkdown(_ report: ExecutableDriftReport, home: String = NSHomeDirectory()) -> String {
        let normalizedHome = normalizeHome(home)
        let redact: (String) -> String = { LaunchDiagnostics.redactHome($0, home: normalizedHome) }
        func escapeCell(_ raw: String) -> String {
            redact(raw)
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "|", with: "\\|")
                .trimmingCharacters(in: .whitespaces)
        }
        func codeCell(_ raw: String) -> String {
            "`\(escapeCell(raw).replacingOccurrences(of: "`", with: "'"))`"
        }

        var lines: [String] = [
            "### DirectMetal Executable Drift Audit",
            "",
            "- **Scanned (UTC):** `\(report.scannedAtUtc)`",
            "- **Total Games:** \(report.totalGames) "
                + "(`\(report.updatedCount)` updated · `\(report.missingCount)` missing · "
                + "`\(report.unreadableCount)` unreadable · `\(report.unchangedCount)` unchanged)",
            "- **Status:** \(report.hasDrift ? "**Drift detected**" : "All executables match recorded signatures")",
        ]

        if report.items.isEmpty {
            lines.append("")
            lines.append("_No games registered in library._")
            return lines.joined(separator: "\n") + "\n"
        }

        lines.append("")
        lines.append("| Game | Status | Executable | Changes | Recommendation |")
        lines.append("| :--- | :--- | :--- | :--- | :--- |")

        for item in report.items {
            let statusCell = item.status == .unchanged ? "`unchanged`" : "**`\(item.status.rawValue)`**"
            let changes = formatChanges(item, includeBuildHash: true)
            let changesCell = changes.isEmpty ? "—" : escapeCell(changes)
            lines.append(
                "| \(escapeCell(item.title)) | \(statusCell) | \(codeCell(item.exePath)) | \(changesCell) | \(escapeCell(item.recommendation)) |"
            )
        }

        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Private helpers

    private static func auditEntry(_ entry: GameLibraryEntry) -> ExecutableDriftItem {
        let prevHash = nonEmptyOrNil(entry.buildHash)
        let lookupPath = resolveLookupPath(entry.exePath)

        var isDir: ObjCBool = false
        let exists = !lookupPath.isEmpty && FileManager.default.fileExists(atPath: lookupPath, isDirectory: &isDir)

        guard exists else {
            return ExecutableDriftItem(
                id: entry.id, title: entry.title, exePath: entry.exePath,
                status: .missing, previousBuildHash: prevHash, currentBuildHash: nil,
                addedAPIs: [], removedAPIs: [], addedUpscalers: [], architectureChanged: false,
                recommendation: "Executable not found on disk; verify the install path or external drive mount, or remove the stale library entry."
            )
        }

        guard !isDir.boolValue, let profile = try? PEInspector.inspect(exePath: lookupPath) else {
            return ExecutableDriftItem(
                id: entry.id, title: entry.title, exePath: entry.exePath,
                status: .unreadable, previousBuildHash: prevHash, currentBuildHash: nil,
                addedAPIs: [], removedAPIs: [], addedUpscalers: [], architectureChanged: false,
                recommendation: "File could not be parsed as a valid Windows PE executable; verify game files through your storefront or reinstall."
            )
        }

        let currHash = nonEmptyOrNil(profile.buildHash)
        let prevAPIs = Set(entry.detectedAPIs)
        let currAPIs = Set(profile.detectedAPIs)
        let addedAPIs = Array(currAPIs.subtracting(prevAPIs)).sorted()
        let removedAPIs = Array(prevAPIs.subtracting(currAPIs)).sorted()

        let prevUpscalers = Set(entry.detectedUpscalers)
        let currUpscalers = Set(profile.detectedUpscalers)
        let addedUpscalers = Array(currUpscalers.subtracting(prevUpscalers)).sorted()
        let removedUpscalers = Array(prevUpscalers.subtracting(currUpscalers)).sorted()

        let architectureChanged = entry.architecture != profile.architecture
        let isUpdated = (prevHash != currHash)
            || architectureChanged
            || !addedAPIs.isEmpty || !removedAPIs.isEmpty
            || !addedUpscalers.isEmpty || !removedUpscalers.isEmpty

        let status: ExecutableDriftStatus = isUpdated ? .updated : .unchanged
        let recommendation = buildRecommendation(
            status: status, entry: entry, profile: profile,
            architectureChanged: architectureChanged,
            addedAPIs: addedAPIs, removedAPIs: removedAPIs, addedUpscalers: addedUpscalers
        )

        return ExecutableDriftItem(
            id: entry.id, title: entry.title, exePath: entry.exePath,
            status: status, previousBuildHash: prevHash, currentBuildHash: currHash,
            addedAPIs: addedAPIs, removedAPIs: removedAPIs, addedUpscalers: addedUpscalers,
            architectureChanged: architectureChanged, recommendation: recommendation
        )
    }

    private static func buildRecommendation(
        status: ExecutableDriftStatus,
        entry: GameLibraryEntry,
        profile: PEProfile,
        architectureChanged: Bool,
        addedAPIs: [String],
        removedAPIs: [String],
        addedUpscalers: [String]
    ) -> String {
        guard status == .updated else {
            return "Executable matches recorded PE signature; no action needed."
        }
        if architectureChanged {
            return "Architecture changed (\(entry.architecture) -> \(profile.architecture)); refresh library metadata and review engine and prefix '\(entry.prefixName)' settings."
        }
        if !addedAPIs.isEmpty || !removedAPIs.isEmpty {
            var details: [String] = []
            if !addedAPIs.isEmpty { details.append("added \(addedAPIs.joined(separator: ", "))") }
            if !removedAPIs.isEmpty { details.append("removed \(removedAPIs.joined(separator: ", "))") }
            return "Graphics APIs changed (\(details.joined(separator: "; "))); refresh library metadata and re-verify shader cache for prefix '\(entry.prefixName)'."
        }
        if !addedUpscalers.isEmpty {
            return "New upscaler support detected (\(addedUpscalers.joined(separator: ", "))); refresh library metadata and review upscaling settings."
        }
        return "Executable binary updated since last scan; refresh library metadata to record the new build hash and re-warm shaders if needed."
    }

    private static func formatChanges(_ item: ExecutableDriftItem, includeBuildHash: Bool) -> String {
        guard item.status == .updated else { return "" }
        var parts: [String] = []
        if includeBuildHash, item.previousBuildHash != item.currentBuildHash {
            parts.append("buildHash: \(item.previousBuildHash ?? "none") -> \(item.currentBuildHash ?? "none")")
        }
        if item.architectureChanged { parts.append("arch changed") }
        if !item.addedAPIs.isEmpty { parts.append("+APIs: \(item.addedAPIs.joined(separator: ", "))") }
        if !item.removedAPIs.isEmpty { parts.append("-APIs: \(item.removedAPIs.joined(separator: ", "))") }
        if !item.addedUpscalers.isEmpty { parts.append("+Upscalers: \(item.addedUpscalers.joined(separator: ", "))") }
        return parts.joined(separator: "; ")
    }

    private static func nonEmptyOrNil(_ value: String) -> String? {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }

    private static func resolveLookupPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : (trimmed as NSString).expandingTildeInPath
    }

    private static func normalizeHome(_ home: String) -> String {
        var result = home.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.count > 1 && result.hasSuffix("/") { result.removeLast() }
        return result
    }

    private static func utcTimestamp(from date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
