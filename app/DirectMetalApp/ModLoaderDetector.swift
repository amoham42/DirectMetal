import Foundation

// Fast, read-only Windows Game Mod Loader & DLL Proxy Injection Detector (pure Foundation).
// Performs bounded, symlink-safe shallow inspection of a game root and known engine binary
// subfolders (Binaries/Win64, bin/x64, x64, plugins) to identify mod loaders, recommend
// Wine WINEDLLOVERRIDES entries, and warn about DirectX/upscaler proxy conflicts.

// MARK: - Data model

enum ModLoaderKind: String, Codable, Equatable, Sendable {
    case bepInEx = "BepInEx"
    case melonLoader = "MelonLoader"
    case reFramework = "REFramework / dinput8"
    case scriptExtender = "Script Extender (SKSE/F4SE/NVSE/OBSE/SFSE)"
    case cyberEngineTweaks = "Cyber Engine Tweaks / RED4ext"
    case ue4ss = "UE4SS"
    case smApi = "SMAPI"
    case graphicsProxy = "ReShade / Special K / Custom Graphics DLL Proxy"
    case upscalerMod = "OptiScaler / DLSS-FSR Bridge Mod"
    case customDllProxy = "Custom Win32 DLL Hook"

    var displayName: String { rawValue }
}

enum ModLoaderSeverity: String, Codable, Equatable, Sendable {
    case info, recommendedOverride, conflictWarning

    var displayLabel: String {
        switch self {
        case .info: return "INFO"
        case .recommendedOverride: return "OVERRIDE"
        case .conflictWarning: return "CONFLICT"
        }
    }
}

struct DetectedModLoader: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let kind: ModLoaderKind
    let name: String
    let severity: ModLoaderSeverity
    let evidenceFiles: [String]
    let suggestedDllOverrides: [String: String]
    let advice: String
}

struct ModLoaderScanReport: Codable, Equatable, Sendable {
    let gameDirectory: String
    let detectedLoaders: [DetectedModLoader]
    let mergedWineDllOverrides: String?
    let hasGraphicsProxyConflict: Bool
    let isModded: Bool

    init(
        gameDirectory: String,
        detectedLoaders: [DetectedModLoader],
        mergedWineDllOverrides: String?,
        hasGraphicsProxyConflict: Bool,
        isModded: Bool? = nil
    ) {
        self.gameDirectory = gameDirectory
        self.detectedLoaders = detectedLoaders
        self.mergedWineDllOverrides = mergedWineDllOverrides
        self.hasGraphicsProxyConflict = hasGraphicsProxyConflict
        self.isModded = isModded ?? !detectedLoaders.isEmpty
    }
}

// MARK: - Detector & formatters

enum ModLoaderDetector {
    private struct ScannedEntry {
        let relativePath: String
        let lowerName: String
        let isDirectory: Bool
        let url: URL
    }

    private static let scriptExtenderNames: [String: String] = [
        "skse64_loader.exe": "SKSE64", "f4se_loader.exe": "F4SE",
        "sfse_loader.exe": "SFSE", "nvse_loader.exe": "NVSE", "obse_loader.exe": "OBSE",
    ]
    private static let graphicsProxyFiles: Set<String> = [
        "dxgi.dll", "d3d11.dll", "d3d12.dll", "d3d9.dll", "opengl32.dll", "reshade.ini", "specialk.ini",
    ]
    private static let customProxyDlls: [String: String] = [
        "winhttp.dll": "winhttp", "version.dll": "version",
        "winmm.dll": "winmm", "dwmapi.dll": "dwmapi", "dsound.dll": "dsound",
    ]
    private static let engineBinarySubpaths: [[String]] = [["binaries", "win64"], ["bin", "x64"], ["x64"]]

    /// Scans the game directory resolved from `exePath`, climbing out of nested engine
    /// binary directories (`Binaries/Win64`, `bin/x64`, `x64`) so root mod folders are found.
    static func scan(exePath: String) -> ModLoaderScanReport {
        let trimmed = exePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ModLoaderScanReport(gameDirectory: "", detectedLoaders: [], mergedWineDllOverrides: nil, hasGraphicsProxyConflict: false)
        }
        return scan(gameDirectory: resolveGameDirectory(fromExePath: trimmed))
    }

    /// Performs a fast, read-only, shallow, symlink-safe scan of `gameDirectory`.
    static func scan(gameDirectory: URL) -> ModLoaderScanReport {
        let rootURL = gameDirectory.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
            return ModLoaderScanReport(gameDirectory: rootURL.path, detectedLoaders: [], mergedWineDllOverrides: nil, hasGraphicsProxyConflict: false)
        }

        let entries = collectShallowEntries(in: rootURL)
        var loaders: [DetectedModLoader] = []
        var claimedProxyDlls = Set<String>()

        func files(_ names: Set<String>) -> [String] {
            entries.filter { !$0.isDirectory && names.contains($0.lowerName) }.map(\.relativePath)
        }
        func dirs(_ names: Set<String>) -> [String] {
            entries.filter { $0.isDirectory && names.contains($0.lowerName) }.map(\.relativePath)
        }
        func add(
            _ id: String, _ kind: ModLoaderKind, name: String? = nil,
            severity: ModLoaderSeverity, evidence: [String],
            overrides: [String: String] = [:], advice: String
        ) {
            loaders.append(DetectedModLoader(
                id: id, kind: kind, name: name ?? kind.displayName, severity: severity,
                evidenceFiles: Array(Set(evidence)).sorted(), suggestedDllOverrides: overrides, advice: advice
            ))
        }

        let winhttpFiles = files(["winhttp.dll"])
        let versionFiles = files(["version.dll"])
        let winmmFiles = files(["winmm.dll"])
        let dwmapiFiles = files(["dwmapi.dll"])

        // 1. BepInEx
        let bepEvidence = dirs(["bepinex"]) + files(["doorstop_config.ini"])
        if !bepEvidence.isEmpty {
            claimedProxyDlls.insert("winhttp.dll")
            add("bepinex", .bepInEx, severity: .recommendedOverride, evidence: bepEvidence + winhttpFiles, overrides: ["winhttp": "n,b"],
                advice: "BepInEx uses Unity Doorstop via winhttp.dll. Set WINEDLLOVERRIDES=\"winhttp=n,b\" so Wine loads the native proxy before its builtin DLL.")
        }

        // 2. MelonLoader
        let melonDirs = dirs(["melonloader"])
        if !melonDirs.isEmpty {
            claimedProxyDlls.insert("version.dll")
            add("melonloader", .melonLoader, severity: .recommendedOverride, evidence: melonDirs + versionFiles, overrides: ["version": "n,b"],
                advice: "MelonLoader hooks version.dll on startup. Set WINEDLLOVERRIDES=\"version=n,b\" so Wine loads the native MelonLoader bootstrap.")
        }

        // 3. REFramework / dinput8 hook
        let reEvidence = dirs(["reframework"]) + files(["dinput8.dll"])
        if !reEvidence.isEmpty {
            add("reframework", .reFramework, severity: .recommendedOverride, evidence: reEvidence, overrides: ["dinput8": "n,b"],
                advice: "dinput8.dll hook detected (REFramework or compatible ASI loader). Set WINEDLLOVERRIDES=\"dinput8=n,b\" to enable native injection.")
        }

        // 4. Bethesda Script Extenders (SKSE64 / F4SE / SFSE / NVSE / OBSE)
        let extenderEntries = entries.filter { !$0.isDirectory && scriptExtenderNames[$0.lowerName] != nil }
        if !extenderEntries.isEmpty {
            let evidence = Array(Set(extenderEntries.map(\.relativePath))).sorted()
            let tags = Array(Set(extenderEntries.compactMap { scriptExtenderNames[$0.lowerName] })).sorted()
            add("script-extender", .scriptExtender, name: tags.count == 1 ? "\(tags[0]) Script Extender" : nil,
                severity: .info, evidence: evidence,
                advice: "Launch the game via the script extender executable (\(evidence.joined(separator: ", "))) instead of the vanilla launcher so script plugins load cleanly.")
        }

        // 5. Cyber Engine Tweaks / RED4ext
        let cetEvidence = dirs(["red4ext", "cyber_engine_tweaks"]) + files(["red4ext.dll", "cyber_engine_tweaks.asi"])
        if !cetEvidence.isEmpty {
            claimedProxyDlls.insert("version.dll")
            var overrides = ["version": "n,b"]
            var evidence = cetEvidence + versionFiles
            if !winmmFiles.isEmpty {
                claimedProxyDlls.insert("winmm.dll")
                overrides["winmm"] = "n,b"
                evidence += winmmFiles
            }
            add("cyber-engine-tweaks", .cyberEngineTweaks, severity: .recommendedOverride, evidence: evidence, overrides: overrides,
                advice: "Cyber Engine Tweaks / RED4ext hooks version.dll (and winmm.dll when present). Apply the suggested WINEDLLOVERRIDES so REDengine loads native plugins.")
        }

        // 6. UE4SS
        let ue4ssEvidence = dirs(["ue4ss"]) + files(["ue4ss.dll"])
        if !ue4ssEvidence.isEmpty {
            claimedProxyDlls.insert("dwmapi.dll")
            add("ue4ss", .ue4ss, severity: .recommendedOverride, evidence: ue4ssEvidence + dwmapiFiles, overrides: ["dwmapi": "n,b"],
                advice: "UE4SS injects into Unreal Engine via dwmapi.dll. Set WINEDLLOVERRIDES=\"dwmapi=n,b\" to activate UE4SS under Wine.")
        }

        // 7. SMAPI
        let smapiFiles = files(["stardewmoddingapi.exe"])
        if !smapiFiles.isEmpty {
            add("smapi", .smApi, severity: .info, evidence: smapiFiles,
                advice: "SMAPI detected. Point DirectMetal to StardewModdingAPI.exe so Stardew Valley launches with SMAPI mods enabled.")
        }

        // 8. Graphics DLL Proxy (ReShade / Special K / DirectX / OpenGL)
        let graphicsEvidence = files(graphicsProxyFiles)
        if !graphicsEvidence.isEmpty {
            add("graphics-proxy", .graphicsProxy, severity: .conflictWarning, evidence: graphicsEvidence,
                advice: "Local DirectX/OpenGL proxy DLL or ReShade/Special K config may conflict with DirectMetal's Mullion/DXMT translator. Remove or rename the proxy unless intentionally overridden.")
        }

        // 9. OptiScaler / DLSS-FSR Bridge Mod
        let optiFiles = files(["optiscaler.ini", "dlssg_to_fsr3_amd_is_better.dll"])
        if !optiFiles.isEmpty {
            add("upscaler-mod", .upscalerMod, severity: .conflictWarning, evidence: optiFiles + files(["nvngx.dll"]),
                advice: "Third-party DLSS/FSR bridge mod detected. DirectMetal provides a native MetalFX upscaling bridge; disable or remove OptiScaler/DLSSG mods if you see crashes or artifacts.")
        }

        // 10. Unclaimed Custom Win32 Proxy DLLs
        let unclaimed = entries.filter { !$0.isDirectory && customProxyDlls[$0.lowerName] != nil && !claimedProxyDlls.contains($0.lowerName) }
        if !unclaimed.isEmpty {
            var overrides: [String: String] = [:]
            for entry in unclaimed {
                if let stem = customProxyDlls[entry.lowerName] { overrides[stem] = "n,b" }
            }
            add("custom-dll-proxy", .customDllProxy, severity: .recommendedOverride,
                evidence: unclaimed.map(\.relativePath), overrides: overrides,
                advice: "Standalone Win32 system DLL proxy detected in the game folder. Apply the suggested WINEDLLOVERRIDES if this DLL is an intentional mod hook or ASI loader.")
        }

        return ModLoaderScanReport(
            gameDirectory: rootURL.path,
            detectedLoaders: loaders,
            mergedWineDllOverrides: mergeDllOverrides(from: loaders),
            hasGraphicsProxyConflict: loaders.contains { $0.kind == .graphicsProxy }
        )
    }

    // MARK: Formatters

    static func formatText(_ report: ModLoaderScanReport, home: String = NSHomeDirectory()) -> String {
        let redact: (String) -> String = { LaunchDiagnostics.redactHome($0, home: home) }
        let status = report.isModded
            ? "Modded (\(report.detectedLoaders.count) detected\(report.hasGraphicsProxyConflict ? ", graphics proxy conflict" : ""))"
            : "Clean (no known mod loaders or DLL proxies detected)"

        var lines = [
            "DirectMetal Mod Loader Scan",
            "  Directory: \(redact(report.gameDirectory))",
            "  Status:    \(status)",
        ]
        if let merged = report.mergedWineDllOverrides {
            lines.append("  Overrides: WINEDLLOVERRIDES=\"\(redact(merged))\"")
        }
        if !report.detectedLoaders.isEmpty {
            lines.append("")
            for loader in report.detectedLoaders {
                lines.append("  [\(loader.severity.displayLabel)] \(redact(loader.name)) (\(loader.id))")
                if !loader.evidenceFiles.isEmpty {
                    lines.append("         Evidence: \(loader.evidenceFiles.map(redact).joined(separator: ", "))")
                }
                if !loader.suggestedDllOverrides.isEmpty {
                    lines.append("         Override: \(redact(formatOverrides(loader.suggestedDllOverrides)))")
                }
                lines.append("         Advice:   \(redact(loader.advice))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func formatMarkdown(_ report: ModLoaderScanReport, home: String = NSHomeDirectory()) -> String {
        let redact: (String) -> String = { LaunchDiagnostics.redactHome($0, home: home) }
        func cell(_ raw: String) -> String {
            redact(raw).replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        }

        var lines = [
            "### DirectMetal Mod Loader Scan",
            "",
            "- **Game Directory:** `\(cell(report.gameDirectory))`",
            "- **Modded:** \(report.isModded ? "Yes (\(report.detectedLoaders.count) detected)" : "No")",
            "- **Graphics Proxy Conflict:** \(report.hasGraphicsProxyConflict ? "**Yes**" : "No")",
        ]
        if let merged = report.mergedWineDllOverrides {
            lines.append("- **Suggested `WINEDLLOVERRIDES`:** `\(cell(merged))`")
        }
        lines.append("")

        if report.detectedLoaders.isEmpty {
            lines.append("No known mod loaders or DLL proxy hooks detected.")
        } else {
            lines.append("| Severity | Loader | Evidence | Overrides & Advice |")
            lines.append("| :--- | :--- | :--- | :--- |")
            for loader in report.detectedLoaders {
                let evidence = loader.evidenceFiles.map { "`\(cell($0))`" }.joined(separator: ", ")
                let advice = cell(loader.advice)
                let notes = loader.suggestedDllOverrides.isEmpty
                    ? advice
                    : "`\(cell(formatOverrides(loader.suggestedDllOverrides)))` — \(advice)"
                lines.append("| `\(loader.severity.displayLabel)` | **\(cell(loader.name))** (`\(cell(loader.id))`) | \(evidence) | \(notes) |")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    // MARK: Private helpers

    private static func resolveGameDirectory(fromExePath exePath: String) -> URL {
        let exeDir = URL(fileURLWithPath: exePath).standardizedFileURL.deletingLastPathComponent()
        let dirLower = exeDir.lastPathComponent.lowercased()
        let parentDir = exeDir.deletingLastPathComponent()
        let parentLower = parentDir.lastPathComponent.lowercased()

        if (parentLower == "binaries" && (dirLower == "win64" || dirLower == "win32"))
            || (parentLower == "bin" && (dirLower == "x64" || dirLower == "x86" || dirLower == "win64")) {
            let grandParent = parentDir.deletingLastPathComponent()
            if grandParent.path != "/" { return grandParent }
        } else if dirLower == "x64" || dirLower == "win64" || dirLower == "x86" {
            if parentDir.path != "/" { return parentDir }
        }
        return exeDir
    }

    private static func collectShallowEntries(in rootURL: URL) -> [ScannedEntry] {
        let rootEntries = listNonSymlinkEntries(in: rootURL, prefix: "")
        var collected = rootEntries
        var primaryScopes: [[ScannedEntry]] = [rootEntries]

        for subpath in engineBinarySubpaths {
            var currentEntries = rootEntries
            var matchedDir: ScannedEntry?
            for component in subpath {
                guard let next = currentEntries.first(where: { $0.isDirectory && $0.lowerName == component }) else {
                    matchedDir = nil
                    break
                }
                matchedDir = next
                currentEntries = listNonSymlinkEntries(in: next.url, prefix: next.relativePath)
            }
            if matchedDir != nil {
                collected.append(contentsOf: currentEntries)
                primaryScopes.append(currentEntries)
            }
        }

        let inspectedSubfolders: Set<String> = ["plugins", "ue4ss", "red4ext"]
        for scope in primaryScopes {
            for entry in scope where entry.isDirectory && inspectedSubfolders.contains(entry.lowerName) {
                collected.append(contentsOf: listNonSymlinkEntries(in: entry.url, prefix: entry.relativePath))
            }
        }
        return collected
    }

    private static func listNonSymlinkEntries(in directory: URL, prefix: String) -> [ScannedEntry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: []
        ) else { return [] }

        var result: [ScannedEntry] = []
        result.reserveCapacity(items.count)
        for item in items {
            guard let values = try? item.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else { continue }
            let name = item.lastPathComponent
            let isDir = values.isDirectory == true
            let suffix = isDir ? "\(name)/" : name
            let relative = prefix.isEmpty ? suffix : "\(prefix)\(suffix)"
            result.append(ScannedEntry(relativePath: relative, lowerName: name.lowercased(), isDirectory: isDir, url: item))
        }
        return result.sorted {
            $0.lowerName != $1.lowerName ? $0.lowerName < $1.lowerName : $0.relativePath < $1.relativePath
        }
    }

    private static func mergeDllOverrides(from loaders: [DetectedModLoader]) -> String? {
        var merged: [String: String] = [:]
        for loader in loaders {
            for (dll, mode) in loader.suggestedDllOverrides {
                let key = dll.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = mode.trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty, !value.isEmpty { merged[key] = value }
            }
        }
        return merged.isEmpty ? nil : formatOverrides(merged)
    }

    private static func formatOverrides(_ overrides: [String: String]) -> String {
        overrides.keys.sorted().compactMap { key in
            overrides[key].map { "\(key)=\($0)" }
        }.joined(separator: ";")
    }
}
