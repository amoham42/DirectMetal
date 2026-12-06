import Darwin
import Foundation

// Zero-spawn, atomic Wine prefix registry quick-tuner (`user.reg`).
// Preserves UTF-8 BOM, CRLF/LF line endings, timestamps, `#time=` directives,
// comments, unrelated sections, and multi-line `hex:...\` continuations.

enum PrefixRegistryTunerError: Error, LocalizedError, Equatable, Sendable {
    case prefixNotFound(String)
    case registryFileMissing(String)
    case invalidValue(String)
    case ioFailed(String)

    var errorDescription: String? {
        switch self {
        case .prefixNotFound(let m), .registryFileMissing(let m), .invalidValue(let m), .ioFailed(let m):
            return m
        }
    }
}

struct PrefixRegistryEditResult: Codable, Equatable, Sendable {
    let prefixName: String
    let hiveFile: String
    let section: String
    let key: String
    let previousValue: String?
    let newValue: String?
    let changed: Bool
}

enum PrefixRegistryTuner {
    static let logPixelsSection = #"Control Panel\\Desktop"#
    static let explorerSection = #"Software\\Wine\\Explorer"#
    static let explorerDesktopsSection = #"Software\\Wine\\Explorer\\Desktops"#
    static let dllOverridesSection = #"Software\\Wine\\DllOverrides"#
    static let driversSection = #"Software\\Wine\\Drivers"#

    private static let allowedDllModes: Set<String> = ["", "native", "builtin", "native,builtin", "builtin,native"]
    private static let horizWS = CharacterSet(charactersIn: " \t")

    // MARK: - High-Level Presets (prefixURL)

    /// Sets Windows system DPI (`LogPixels` DWORD in `[Control Panel\\Desktop]`). Valid range: `72...384`.
    @discardableResult
    static func setLogPixelsDPI(_ dpi: Int, in prefixURL: URL, prefixName: String? = nil) throws -> PrefixRegistryEditResult {
        guard (72...384).contains(dpi) else {
            throw PrefixRegistryTunerError.invalidValue("DPI must be between 72 and 384 (got \(dpi)).")
        }
        let regURL = try resolveUserRegURL(in: prefixURL, prefixName: prefixName)
        return try applyKeyEdit(
            hiveURL: regURL, section: logPixelsSection, key: "LogPixels",
            encodedValue: String(format: "dword:%08x", dpi), prefixName: prefixName ?? prefixURL.lastPathComponent
        )
    }

    /// Enables (`WxH`, width `640...7680`, height `480...4320`) or disables (`nil`) a Wine virtual desktop.
    @discardableResult
    static func setVirtualDesktop(
        resolution: String?, desktopName: String = "Default", in prefixURL: URL, prefixName: String? = nil
    ) throws -> [PrefixRegistryEditResult] {
        try validateDesktopName(desktopName)
        let normalizedRes = try resolution.map(parseVirtualDesktopResolution)
        let regURL = try resolveUserRegURL(in: prefixURL, prefixName: prefixName)
        let name = prefixName ?? prefixURL.lastPathComponent
        if let res = normalizedRes {
            let e1 = try applyKeyEdit(hiveURL: regURL, section: explorerSection, key: "Desktop", encodedValue: encodeRegString(desktopName), prefixName: name)
            let e2 = try applyKeyEdit(hiveURL: regURL, section: explorerDesktopsSection, key: desktopName, encodedValue: encodeRegString(res), prefixName: name)
            return [e1, e2]
        }
        return [try applyKeyEdit(hiveURL: regURL, section: explorerSection, key: "Desktop", encodedValue: nil, prefixName: name)]
    }

    /// Sets or deletes (`mode == nil`) a Wine DLL override in `[Software\\Wine\\DllOverrides]`.
    @discardableResult
    static func setDllOverride(dll: String, mode: String?, in prefixURL: URL, prefixName: String? = nil) throws -> PrefixRegistryEditResult {
        let normalizedDll = try normalizeDllName(dll)
        let encoded: String? = try mode.map { raw in
            let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard allowedDllModes.contains(norm) else {
                throw PrefixRegistryTunerError.invalidValue(
                    "Invalid DLL override mode '\(raw)'. Expected \"\", native, builtin, native,builtin, or builtin,native."
                )
            }
            return encodeRegString(norm)
        }
        let regURL = try resolveUserRegURL(in: prefixURL, prefixName: prefixName)
        return try applyKeyEdit(
            hiveURL: regURL, section: dllOverridesSection, key: normalizedDll,
            encodedValue: encoded, prefixName: prefixName ?? prefixURL.lastPathComponent
        )
    }

    /// Sets or deletes (`nil`) the Wine audio driver (`[Software\\Wine\\Drivers] "Audio"`).
    @discardableResult
    static func setAudioDriver(_ driver: String?, in prefixURL: URL, prefixName: String? = nil) throws -> PrefixRegistryEditResult {
        let encoded: String? = try driver.map { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.unicodeScalars.allSatisfy({ isAsciiAlnum($0) || $0 == "," || $0 == "_" || $0 == "-" }) else {
                throw PrefixRegistryTunerError.invalidValue("Invalid audio driver '\(raw)'. Allowed characters: [A-Za-z0-9,_-].")
            }
            return encodeRegString(trimmed)
        }
        let regURL = try resolveUserRegURL(in: prefixURL, prefixName: prefixName)
        return try applyKeyEdit(
            hiveURL: regURL, section: driversSection, key: "Audio",
            encodedValue: encoded, prefixName: prefixName ?? prefixURL.lastPathComponent
        )
    }

    // MARK: - High-Level Presets (prefixName + PrefixManager)

    @discardableResult
    static func setLogPixelsDPI(_ dpi: Int, prefixName: String, prefixManager: PrefixManager = PrefixManager()) throws -> PrefixRegistryEditResult {
        try setLogPixelsDPI(dpi, in: prefixManager.prefixURL(named: prefixName), prefixName: prefixName)
    }

    @discardableResult
    static func setVirtualDesktop(
        resolution: String?, desktopName: String = "Default", prefixName: String, prefixManager: PrefixManager = PrefixManager()
    ) throws -> [PrefixRegistryEditResult] {
        try setVirtualDesktop(resolution: resolution, desktopName: desktopName, in: prefixManager.prefixURL(named: prefixName), prefixName: prefixName)
    }

    @discardableResult
    static func setDllOverride(
        dll: String, mode: String?, prefixName: String, prefixManager: PrefixManager = PrefixManager()
    ) throws -> PrefixRegistryEditResult {
        try setDllOverride(dll: dll, mode: mode, in: prefixManager.prefixURL(named: prefixName), prefixName: prefixName)
    }

    @discardableResult
    static func setAudioDriver(_ driver: String?, prefixName: String, prefixManager: PrefixManager = PrefixManager()) throws -> PrefixRegistryEditResult {
        try setAudioDriver(driver, in: prefixManager.prefixURL(named: prefixName), prefixName: prefixName)
    }

    // MARK: - Low-Level Line-Preserving Hive Editor

    /// Atomically upserts or deletes a single quoted registry key within a Wine `.reg` hive file.
    @discardableResult
    static func applyKeyEdit(
        hiveURL: URL, section: String, key: String, encodedValue: String?, prefixName: String? = nil
    ) throws -> PrefixRegistryEditResult {
        try validateLowLevelArgs(section: section, key: key, encodedValue: encodedValue)

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: hiveURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw PrefixRegistryTunerError.registryFileMissing("Registry file not found: \(hiveURL.path)")
        }
        let rawData: Data
        do { rawData = try Data(contentsOf: hiveURL) } catch {
            throw PrefixRegistryTunerError.ioFailed("Failed to read \(hiveURL.path): \(error.localizedDescription)")
        }

        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        let hasBOM = rawData.count >= 3 && rawData[0] == bom[0] && rawData[1] == bom[1] && rawData[2] == bom[2]
        let payload = hasBOM ? Data(rawData.dropFirst(3)) : rawData
        let usedUTF8: Bool
        let text: String
        if let utf8 = String(data: payload, encoding: .utf8) {
            (text, usedUTF8) = (utf8, true)
        } else if let latin1 = String(data: payload, encoding: .isoLatin1) {
            (text, usedUTF8) = (latin1, false)
        } else {
            throw PrefixRegistryTunerError.ioFailed("Unable to decode registry file \(hiveURL.path).")
        }

        let targetSec = normalizeSection(section)
        var (lines, lineEnding, hadTrailingNewline) = splitLines(text)
        let match = locateSectionAndKey(in: lines, targetSectionLookup: targetSec.lookupKey, targetKeyLower: key.lowercased())
        let previousValue = match.keyRange.map { extractEncodedValue(lines: lines, range: $0, lineEnding: lineEnding) }
        var changed = false

        if let newEncoded = encodedValue {
            let formattedLine = "\(encodeRegString(key))=\(newEncoded)"
            if let keyRange = match.keyRange {
                if previousValue != newEncoded || !match.duplicates.isEmpty {
                    for dup in match.duplicates.reversed() { lines.removeSubrange(dup) }
                    lines.replaceSubrange(keyRange, with: [formattedLine])
                    changed = true
                }
            } else if let secStart = match.sectionStart, let secEnd = match.sectionEnd {
                var insertIdx = secEnd
                while insertIdx > secStart + 1 && isBlankLine(lines[insertIdx - 1]) { insertIdx -= 1 }
                lines.insert(formattedLine, at: insertIdx)
                changed = true
            } else {
                if !lines.isEmpty && !isBlankLine(lines[lines.count - 1]) { lines.append("") }
                lines.append("[\(targetSec.wineEscaped)] \(Int(Date().timeIntervalSince1970))")
                lines.append(formattedLine)
                changed = true
            }
        } else if let keyRange = match.keyRange {
            for dup in match.duplicates.reversed() { lines.removeSubrange(dup) }
            lines.removeSubrange(keyRange)
            changed = true
        }

        if changed {
            let needsTrailing = hadTrailingNewline || text.isEmpty
            let serialized = lines.isEmpty ? "" : lines.joined(separator: lineEnding) + (needsTrailing ? lineEnding : "")
            guard let bodyData = serialized.data(using: usedUTF8 ? .utf8 : .isoLatin1) else {
                throw PrefixRegistryTunerError.ioFailed("Failed to encode registry contents for \(hiveURL.path).")
            }
            var outData = Data()
            if hasBOM { outData.append(contentsOf: bom) }
            outData.append(bodyData)
            try atomicReplaceFile(at: hiveURL, with: outData)
        }

        return PrefixRegistryEditResult(
            prefixName: prefixName ?? hiveURL.deletingLastPathComponent().lastPathComponent,
            hiveFile: hiveURL.lastPathComponent,
            section: targetSec.wineEscaped,
            key: key,
            previousValue: previousValue,
            newValue: encodedValue,
            changed: changed
        )
    }

    // MARK: - Formatting

    static func formatText(_ results: [PrefixRegistryEditResult]) -> String {
        guard !results.isEmpty else { return "No registry changes." }
        var out: [String] = []
        var lastHeader: String?
        for r in results {
            let header = "Prefix: \(r.prefixName) (\(r.hiveFile))"
            if header != lastHeader { out.append(header); lastHeader = header }
            let loc = "  [\(r.section)] \"\(r.key)\""
            if !r.changed {
                out.append(r.newValue.map { "\(loc) = \($0) (unchanged)" } ?? "\(loc) (absent, unchanged)")
            } else if let prev = r.previousValue, let next = r.newValue {
                out.append("\(loc): \(prev) -> \(next) (updated)")
            } else if let next = r.newValue {
                out.append("\(loc) = \(next) (added)")
            } else if let prev = r.previousValue {
                out.append("\(loc): \(prev) -> <deleted> (deleted)")
            }
        }
        return out.joined(separator: "\n")
    }

    // MARK: - Internal Helpers

    private struct SectionMatch {
        let sectionStart: Int?
        let sectionEnd: Int?
        let keyRange: ClosedRange<Int>?
        let duplicates: [ClosedRange<Int>]
    }

    private static func resolveUserRegURL(in prefixURL: URL, prefixName: String?) throws -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: prefixURL.path, isDirectory: &isDir), isDir.boolValue else {
            let label = prefixName.map { "'\($0)' " } ?? ""
            throw PrefixRegistryTunerError.prefixNotFound("Wine prefix \(label)not found at \(prefixURL.path).")
        }
        let userRegURL = prefixURL.appendingPathComponent("user.reg")
        var regIsDir: ObjCBool = false
        guard fm.fileExists(atPath: userRegURL.path, isDirectory: &regIsDir), !regIsDir.boolValue else {
            throw PrefixRegistryTunerError.registryFileMissing("Registry file not found: \(userRegURL.path)")
        }
        return userRegURL
    }

    private static func validateLowLevelArgs(section: String, key: String, encodedValue: String?) throws {
        let hasCtrl: (String) -> Bool = { $0.contains("\n") || $0.contains("\r") || $0.contains("\0") }
        guard !section.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !hasCtrl(section), !section.contains("["), !section.contains("]") else {
            throw PrefixRegistryTunerError.invalidValue("Invalid registry section: '\(section)'.")
        }
        guard !key.isEmpty, !hasCtrl(key) else {
            throw PrefixRegistryTunerError.invalidValue("Invalid registry key: '\(key)'.")
        }
        if let val = encodedValue, hasCtrl(val) {
            throw PrefixRegistryTunerError.invalidValue("Registry value cannot contain newlines or NUL bytes.")
        }
    }

    private static func validateDesktopName(_ name: String) throws {
        guard !name.isEmpty, name.unicodeScalars.allSatisfy({ isAsciiAlnum($0) || $0 == "_" || $0 == "-" }) else {
            throw PrefixRegistryTunerError.invalidValue("Invalid virtual desktop name '\(name)'. Use only [A-Za-z0-9_-].")
        }
    }

    private static func parseVirtualDesktopResolution(_ raw: String) throws -> String {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(omittingEmptySubsequences: false, whereSeparator: { $0 == "x" || $0 == "X" })
        guard parts.count == 2,
              !parts[0].isEmpty, parts[0].unicodeScalars.allSatisfy(isAsciiDigit),
              !parts[1].isEmpty, parts[1].unicodeScalars.allSatisfy(isAsciiDigit),
              let w = Int(parts[0]), let h = Int(parts[1]),
              (640...7680).contains(w), (480...4320).contains(h) else {
            throw PrefixRegistryTunerError.invalidValue("Invalid virtual desktop resolution '\(raw)'. Expected WxH (640...7680 x 480...4320).")
        }
        return "\(w)x\(h)"
    }

    private static func normalizeDllName(_ raw: String) throws -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".dll") { name = String(name.dropLast(4)) }
        guard !name.isEmpty, name.unicodeScalars.allSatisfy({ isAsciiAlnum($0) || $0 == "." || $0 == "_" || $0 == "-" }) else {
            throw PrefixRegistryTunerError.invalidValue("Invalid DLL name '\(raw)'. Allowed characters: [A-Za-z0-9._-].")
        }
        return name
    }

    private static func isAsciiDigit(_ s: UnicodeScalar) -> Bool { s.value >= 48 && s.value <= 57 }
    private static func isAsciiAlnum(_ s: UnicodeScalar) -> Bool {
        (s.value >= 65 && s.value <= 90) || (s.value >= 97 && s.value <= 122) || isAsciiDigit(s)
    }
    private static func isBlankLine(_ line: String) -> Bool { line.trimmingCharacters(in: horizWS).isEmpty }

    private static func encodeRegString(_ raw: String) -> String {
        "\"\(raw.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }

    private static func normalizeSection(_ raw: String) -> (wineEscaped: String, lookupKey: String) {
        var logical = "", idx = raw.startIndex
        while idx < raw.endIndex {
            let next = raw.index(after: idx)
            if raw[idx] == "\\", next < raw.endIndex, raw[next] == "\\" {
                logical.append("\\"); idx = raw.index(after: next)
            } else {
                logical.append(raw[idx]); idx = next
            }
        }
        return (logical.replacingOccurrences(of: "\\", with: "\\\\"), logical.lowercased())
    }

    private static func locateSectionAndKey(in lines: [String], targetSectionLookup: String, targetKeyLower: String) -> SectionMatch {
        var sectionStart: Int?, sectionEnd: Int?, keyRange: ClosedRange<Int>?
        var duplicates: [ClosedRange<Int>] = []
        var i = 0, inTarget = false
        while i < lines.count {
            let line = lines[i]
            if let header = parseSectionHeader(line) {
                if inTarget { sectionEnd = i; break }
                if normalizeSection(header).lookupKey == targetSectionLookup { sectionStart = i; inTarget = true }
                i += 1
                continue
            }
            let trimmed = line.trimmingCharacters(in: horizWS)
            if trimmed.hasPrefix("\"") || trimmed.hasPrefix("@") {
                var end = i
                while end + 1 < lines.count && lines[end].hasSuffix("\\") { end += 1 }
                if inTarget, let parsed = parseQuotedKeyLine(line), parsed.key.lowercased() == targetKeyLower {
                    if keyRange == nil { keyRange = i...end } else { duplicates.append(i...end) }
                }
                i = end + 1
                continue
            }
            i += 1
        }
        if inTarget && sectionEnd == nil { sectionEnd = lines.count }
        return SectionMatch(sectionStart: sectionStart, sectionEnd: sectionEnd, keyRange: keyRange, duplicates: duplicates)
    }

    private static func parseSectionHeader(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: horizWS)
        guard trimmed.hasPrefix("["), let closeIdx = trimmed.lastIndex(of: "]") else { return nil }
        let trailing = String(trimmed[trimmed.index(after: closeIdx)...]).trimmingCharacters(in: horizWS)
        guard trailing.unicodeScalars.allSatisfy({ isAsciiDigit($0) || $0 == " " || $0 == "\t" }) else { return nil }
        let innerStart = trimmed.index(after: trimmed.startIndex)
        return innerStart < closeIdx ? String(trimmed[innerStart..<closeIdx]) : nil
    }

    private static func parseQuotedKeyLine(_ line: String) -> (key: String, rawValue: String)? {
        let trimmed = line.trimmingCharacters(in: horizWS)
        guard trimmed.hasPrefix("\"") else { return nil }
        var idx = trimmed.index(after: trimmed.startIndex)
        var chars: [Character] = [], closed = false
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if ch == "\\" {
                let next = trimmed.index(after: idx)
                guard next < trimmed.endIndex else { return nil }
                chars.append(trimmed[next]); idx = trimmed.index(after: next)
            } else if ch == "\"" {
                closed = true; idx = trimmed.index(after: idx); break
            } else {
                chars.append(ch); idx = trimmed.index(after: idx)
            }
        }
        guard closed else { return nil }
        while idx < trimmed.endIndex && (trimmed[idx] == " " || trimmed[idx] == "\t") { idx = trimmed.index(after: idx) }
        guard idx < trimmed.endIndex, trimmed[idx] == "=" else { return nil }
        return (String(chars), String(trimmed[trimmed.index(after: idx)...]))
    }

    private static func extractEncodedValue(lines: [String], range: ClosedRange<Int>, lineEnding: String) -> String {
        guard let first = parseQuotedKeyLine(lines[range.lowerBound]) else { return "" }
        if range.lowerBound == range.upperBound { return first.rawValue }
        return ([first.rawValue] + lines[(range.lowerBound + 1)...range.upperBound]).joined(separator: lineEnding)
    }

    private static func splitLines(_ text: String) -> (lines: [String], lineEnding: String, hadTrailingNewline: Bool) {
        guard !text.isEmpty else { return ([], "\n", false) }
        var lines: [String] = [], sawCRLF = false
        let scalars = text.unicodeScalars
        var lineStart = scalars.startIndex, idx = scalars.startIndex
        while idx < scalars.endIndex {
            if scalars[idx] == "\n" {
                var lineEnd = idx
                if lineEnd > lineStart, scalars[scalars.index(before: lineEnd)] == "\r" {
                    sawCRLF = true; lineEnd = scalars.index(before: lineEnd)
                }
                lines.append(String(scalars[lineStart..<lineEnd]))
                idx = scalars.index(after: idx); lineStart = idx
            } else {
                idx = scalars.index(after: idx)
            }
        }
        let hadTrailing = (lineStart == scalars.endIndex)
        if !hadTrailing { lines.append(String(scalars[lineStart..<scalars.endIndex])) }
        return (lines, sawCRLF ? "\r\n" : "\n", hadTrailing)
    }

    private static func atomicReplaceFile(at targetURL: URL, with data: Data) throws {
        var st = stat()
        let mode: mode_t = (stat(targetURL.path, &st) == 0) ? (st.st_mode & 0o7777) : 0o644
        let tempName = ".\(targetURL.lastPathComponent).tmp.\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString)"
        let tempURL = targetURL.deletingLastPathComponent().appendingPathComponent(tempName)
        var moved = false
        defer { if !moved { _ = unlink(tempURL.path) } }
        do { try data.write(to: tempURL, options: []) } catch {
            throw PrefixRegistryTunerError.ioFailed("Failed to write temporary file \(tempURL.path): \(error.localizedDescription)")
        }
        if chmod(tempURL.path, mode) != 0 {
            throw PrefixRegistryTunerError.ioFailed("Failed to set permissions on \(tempURL.path): \(String(cString: strerror(errno)))")
        }
        if Darwin.rename(tempURL.path, targetURL.path) != 0 {
            throw PrefixRegistryTunerError.ioFailed("Failed to replace \(targetURL.path): \(String(cString: strerror(errno)))")
        }
        moved = true
    }
}
