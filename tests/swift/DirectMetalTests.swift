import AppKit
import Darwin
import Foundation

// MARK: - Minimal Test Harness (zero external dependencies)

private struct TestFailure: Error, CustomStringConvertible {
    let message: String
    let file: StaticString
    let line: UInt

    var description: String { "\(message) (\(file):\(line))" }
}

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String,
    file: StaticString = #fileID,
    line: UInt = #line
) throws {
    if !condition() {
        throw TestFailure(message: message, file: file, line: line)
    }
}

private func expectEqual<T: Equatable>(
    _ actual: T,
    _ expected: T,
    _ message: String = "",
    file: StaticString = #fileID,
    line: UInt = #line
) throws {
    if actual != expected {
        let prefix = message.isEmpty ? "" : "\(message): "
        throw TestFailure(message: "\(prefix)expected \(expected), got \(actual)", file: file, line: line)
    }
}

private func expectNil<T>(
    _ value: T?,
    _ message: String = "",
    file: StaticString = #fileID,
    line: UInt = #line
) throws {
    if let value {
        let prefix = message.isEmpty ? "" : "\(message): "
        throw TestFailure(message: "\(prefix)expected nil, got \(value)", file: file, line: line)
    }
}

@discardableResult
private func expectNotNil<T>(
    _ value: T?,
    _ message: String = "",
    file: StaticString = #fileID,
    line: UInt = #line
) throws -> T {
    guard let value else {
        let prefix = message.isEmpty ? "" : "\(message): "
        throw TestFailure(message: "\(prefix)expected non-nil value", file: file, line: line)
    }
    return value
}

private func expectThrows<T>(
    _ message: String,
    file: StaticString = #fileID,
    line: UInt = #line,
    _ body: () throws -> T,
    verify: ((Error) -> Bool)? = nil
) throws {
    do {
        _ = try body()
    } catch {
        if let verify, !verify(error) {
            throw TestFailure(message: "\(message): threw unexpected error \(error)", file: file, line: line)
        }
        return
    }
    throw TestFailure(message: "\(message): expected error to be thrown", file: file, line: line)
}

// MARK: - Synthetic PE & Fuzzing Helpers

private extension Data {
    mutating func writeUInt16LE(_ value: UInt16, at offset: Int) {
        self[offset] = UInt8(value & 0xFF)
        self[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    mutating func writeUInt32LE(_ value: UInt32, at offset: Int) {
        self[offset] = UInt8(value & 0xFF)
        self[offset + 1] = UInt8((value >> 8) & 0xFF)
        self[offset + 2] = UInt8((value >> 16) & 0xFF)
        self[offset + 3] = UInt8((value >> 24) & 0xFF)
    }
}

private func makeSyntheticPE(
    is64Bit: Bool,
    timeDateStamp: UInt32 = 0x6543_2100,
    sizeOfImage: UInt32 = 0x0010_0000,
    importedDLLs: [String] = [],
    extraPadding: Int = 0
) -> Data {
    let peOffset = 0x40
    let coffOffset = peOffset + 4
    let optOffset = coffOffset + 20
    let optSize: UInt16 = is64Bit ? 240 : 224
    let dataDirBase = optOffset + (is64Bit ? 112 : 96)
    let numRvaOffset = optOffset + (is64Bit ? 108 : 92)
    let secBase = optOffset + Int(optSize)
    let rawSectionOffset = 0x200
    let sectionVA: UInt32 = 0x2000
    let sectionRawSize = importedDLLs.isEmpty ? 0 : 0x400

    let totalSize = max(rawSectionOffset + sectionRawSize, 0x200) + max(extraPadding, 0)
    var data = Data(repeating: 0, count: totalSize)

    // DOS header ("MZ" + e_lfanew)
    data.writeUInt16LE(0x5A4D, at: 0x00)
    data.writeUInt32LE(UInt32(peOffset), at: 0x3C)

    // PE\0\0 signature
    data.writeUInt32LE(0x0000_4550, at: peOffset)

    // COFF header
    data.writeUInt16LE(is64Bit ? 0x8664 : 0x014C, at: coffOffset + 0)
    data.writeUInt16LE(importedDLLs.isEmpty ? 0 : 1, at: coffOffset + 2)
    data.writeUInt32LE(timeDateStamp, at: coffOffset + 4)
    data.writeUInt16LE(optSize, at: coffOffset + 16)

    // Optional header
    data.writeUInt16LE(is64Bit ? 0x020B : 0x010B, at: optOffset + 0)
    data.writeUInt32LE(sizeOfImage, at: optOffset + 56)
    data.writeUInt32LE(16, at: numRvaOffset)

    if !importedDLLs.isEmpty {
        // DataDirectory[1] = Import Table
        data.writeUInt32LE(sectionVA, at: dataDirBase + 1 * 8)
        data.writeUInt32LE(UInt32((importedDLLs.count + 1) * 20), at: dataDirBase + 1 * 8 + 4)

        // Section 0 (.idata)
        data.writeUInt32LE(UInt32(sectionRawSize), at: secBase + 8)
        data.writeUInt32LE(sectionVA, at: secBase + 12)
        data.writeUInt32LE(UInt32(sectionRawSize), at: secBase + 16)
        data.writeUInt32LE(UInt32(rawSectionOffset), at: secBase + 20)

        var strRelOffset = (importedDLLs.count + 1) * 20
        for (i, dll) in importedDLLs.enumerated() {
            let descOff = rawSectionOffset + i * 20
            data.writeUInt32LE(1, at: descOff + 0) // OriginalFirstThunk (non-zero)
            data.writeUInt32LE(sectionVA + UInt32(strRelOffset), at: descOff + 12) // Name RVA
            data.writeUInt32LE(1, at: descOff + 16) // FirstThunk (non-zero)

            let bytes = Array(dll.utf8)
            for (j, b) in bytes.enumerated() {
                data[rawSectionOffset + strRelOffset + j] = b
            }
            data[rawSectionOffset + strRelOffset + bytes.count] = 0
            strRelOffset += bytes.count + 1
        }
    }

    return data
}

private struct Xorshift64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        var x = state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        state = x
        return x
    }

    mutating func randomData(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        var i = 0
        while i < count {
            var v = next()
            for _ in 0..<8 where i < count {
                bytes[i] = UInt8(truncatingIfNeeded: v)
                v >>= 8
                i += 1
            }
        }
        return Data(bytes)
    }
}

private func setEnv(_ key: String, _ value: String?) {
    if let value {
        setenv(key, value, 1)
    } else {
        unsetenv(key)
    }
}

// MARK: - Test Suite Entrypoint

@main
struct DirectMetalTests {
    static func main() {
        exit(runSuite())
    }

    private static func runSuite() -> Int32 {
        let suiteStart = DispatchTime.now().uptimeNanoseconds
        let fm = FileManager.default
        let tempRoot = URL(fileURLWithPath: "/tmp/dm_swift_tests_\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        } catch {
            fputs("[FAIL] test setup: could not create temp root \(tempRoot.path): \(error)\n", stderr)
            return 1
        }
        defer { try? fm.removeItem(at: tempRoot) }

        // Isolate all DirectMetal storage paths BEFORE any lazy singleton initializes.
        let tempPECache = tempRoot.appendingPathComponent("pe_inspect_cache.json")
        let tempControllerProfiles = tempRoot.appendingPathComponent("controller_profiles.json")
        let tempLibraryDir = tempRoot.appendingPathComponent("library", isDirectory: true)
        let tempPrefixesDir = tempRoot.appendingPathComponent("prefixes", isDirectory: true)
        let tempBasePrefixCache = tempRoot.appendingPathComponent("base_prefixes", isDirectory: true)
        let tempHome = tempRoot.appendingPathComponent("home", isDirectory: true)
        try? fm.createDirectory(at: tempHome, withIntermediateDirectories: true)

        setEnv("DIRECTMETAL_PE_CACHE_PATH", tempPECache.path)
        setEnv("DIRECTMETAL_DISABLE_PE_CACHE", nil)
        setEnv("DIRECTMETAL_CONTROLLER_PROFILES", tempControllerProfiles.path)
        setEnv("DIRECTMETAL_LIBRARY_DIR", tempLibraryDir.path)
        setEnv("DIRECTMETAL_PREFIX_ROOT", tempPrefixesDir.path)
        setEnv("DIRECTMETAL_BASE_PREFIX_CACHE", tempBasePrefixCache.path)
        setEnv("DIRECTMETAL_GAME_PROFILES", nil)
        setEnv("DIRECTMETAL_DISABLE_UPDATE_CHECK", nil)
        setEnv("DIRECTMETAL_ALLOW_INSECURE_UPDATE_HTTP", nil)
        setEnv("DIRECTMETAL_UPDATE_EDITION", nil)
        setEnv("DIRECTMETAL_SCAN_DIR", nil)
        setEnv("HOME", tempHome.path)

        let tests: [(String, () throws -> Void)] = [
            ("PEInspector: rejects missing, empty, non-MZ, and truncated PE files", {
                try testPEInspectorRejectsInvalidFiles(tempRoot: tempRoot)
            }),
            ("PEInspector: parses synthetic valid PE32+ (64-bit) header and imports", {
                try testPEInspectorPE32Plus(tempRoot: tempRoot)
            }),
            ("PEInspector: parses synthetic valid PE32 (32-bit) header", {
                try testPEInspectorPE32(tempRoot: tempRoot)
            }),
            ("PEInspector: disk cache hit and mtime/size/neighborhood invalidation", {
                try testPEInspectorDiskCacheAndInvalidation(tempRoot: tempRoot, cacheFile: tempPECache)
            }),
            ("GameLibraryManager: canonicalPath, stableID, deriveTitle, defaultPrefixName", {
                try testGameLibraryPathAndTitleHelpers(tempRoot: tempRoot)
            }),
            ("GameLibraryManager: splitArguments quoting and escaping edge cases", {
                try testGameLibrarySplitArguments()
            }),
            ("GameLibraryManager: tolerant GameLibraryEntry JSON decoding", {
                try testGameLibraryEntryTolerantDecoding()
            }),
            ("GameProfileRegistry: loads 50+ profiles, matches titles, rejects ambiguous remakes", {
                try testGameProfileRegistry(tempRoot: tempRoot)
            }),
            ("GameLibraryManager: GOG Galaxy and Epic Games Store scanning in temp prefix", {
                try testGOGAndEpicScanning(tempRoot: tempRoot)
            }),
            ("ControllerMappingManager: all 6 presets, CLI aliases and deadzone clamping", {
                try testControllerPresetsAndDeadzones()
            }),
            ("ControllerMappingManager: inheritance, SDL_GAMECONTROLLERCONFIG, stock empty env, reset", {
                try testControllerPersistenceAndSDLConfig(profilesFile: tempControllerProfiles)
            }),
            ("UpdateChecker: semantic version comparison and tag filtering", {
                try testUpdateCheckerSemver()
            }),
            ("UpdateChecker & AppUpdater: file:// fixtures, prerelease/tag skipping, HTTP refusal", {
                try testUpdateCheckerFixturesAndHTTPPolicy(tempRoot: tempRoot)
            }),
            ("AppUpdater: .sha256 sidecar and SHA256SUMS parsing", {
                try testAppUpdaterChecksumParsing(tempRoot: tempRoot)
            }),
            ("GameArtworkManager: fuzz safety on 70+ malformed/truncated/random PE & ICO buffers", {
                try testGameArtworkManagerFuzzSafety(tempRoot: tempRoot)
            }),
            ("BasePrefixHydrator: valid ASCII fingerprints accepted, path traversal & invalid rejected", {
                try testBasePrefixHydratorFingerprints(tempRoot: tempRoot, cacheRoot: tempBasePrefixCache)
            }),
            ("RuntimeLauncher: resolveBundledResources finds mullion.conf and appVersion returns semver", {
                try testRuntimeLauncherResourcesAndVersion()
            }),
            ("PEInspector & LauncherStyle: detects Vulkan and OpenGL imports and renders API badges", {
                try testPEInspectorVulkanAndOpenGL(tempRoot: tempRoot)
            }),
            ("ShaderCacheManager: listLocalCaches, pruneStaleCaches & parallel SHA-256 export/import", {
                try testShaderCacheListPruneAndParallelRoundTrip(tempRoot: tempRoot)
            }),
            ("GameLibraryManager & LauncherStyle: playtime tracking, formatting & Most Played sort", {
                try testPlaytimeTrackingAndSorting(tempRoot: tempRoot)
            }),
            ("PrefixManager: prefixStats computes disk usage and metadata", {
                try testPrefixManagerStats(tempRoot: tempRoot)
            }),
            ("SteamLibraryLocator: stat-cached manifestIndex returns O(1) hits and invalidates on change", {
                try testSteamManifestIndexCaching(tempRoot: tempRoot)
            }),
            ("DirectMetalSandbox: Seatbelt profile rendering, SBPL escaping & Z: output dir inference", {
                try testSandboxProfileRendering(tempRoot: tempRoot)
            }),
            ("DirectMetalAttestation: ECDSA P-256 sign/verify round-trip, nonce & tamper rejection", {
                try testAttestationSignVerifyAndTamperRejection()
            }),
            ("DisplayCapabilities & LibraryFilter: Retina/ProMotion/HDR formatting, filters & home redaction", {
                try testDisplayCapabilitiesAndLibraryFilters()
            }),
            ("DirectMetalBenchmark: built-in UMA, APFS CoW, SHA-256 & PE microbenchmarks run cleanly", {
                try testBuiltInBenchmarkScorecard()
            }),
            ("GameLibraryManager: portable library + controller backup export/import round-trip", {
                try testLibraryBackupExportAndImport(tempRoot: tempRoot)
            }),
            ("RuntimeLauncher & GameLibraryEntry: FPS cap clamping, env/config & user override precedence", {
                try testFPSCapEnvironmentAndClamping()
            }),
            ("GameLibraryManager & RuntimeLauncher: customEnv parsing, isolation blocklist & WINEDLLOVERRIDES merge", {
                try testCustomEnvParsingAndMerging()
            }),
            ("WineserverPool: effectiveWarmSeconds explicit flag & DIRECTMETAL_WARM_SERVER resolution", {
                try testWineserverPoolEffectiveWarmSeconds()
            }),
            ("ShaderCacheManager: syncFromIndex double-SHA-256 verification & outer archive tamper rejection", {
                try testShaderCacheSyncFromIndexAndTamperRejection(tempRoot: tempRoot)
            }),
            ("GameLibraryEntry & LibraryFilter: isFavorite tolerant decoding, persistence & Favorites filter", {
                try testFavoritesPinningAndFilter(tempRoot: tempRoot)
            }),
            ("PrefixManager: pruneOrphanedPrefixes preserves referenced/default prefixes & supports dry-run", {
                try testPrefixPruneOrphaned(tempRoot: tempRoot)
            }),
            ("CommandPaletteMatcher: exact, prefix, boundary, CamelCase, subsequence & diacritic ranking", {
                try testCommandPaletteMatcherRanking()
            }),
            ("LaunchHistoryStore: JSONL append/load, malformed tolerance, 200-entry cap & redaction", {
                try testLaunchHistoryStorePersistenceAndCap(tempRoot: tempRoot)
            }),
            ("RuntimeManager: retryable HTTP 5xx/429 & transient URLError classification", {
                try testRuntimeDownloadRetryClassification()
            }),
            ("ShortcutExporter: sanitization, shell/XML escaping & Spotlight .app/.command export", {
                try testShortcutExporterAppAndCommand(tempRoot: tempRoot)
            }),
            ("LaunchPlanInspector: pure dry-run resolution, blocked env detection & home redaction", {
                try testLaunchPlanInspectorDryRun(tempRoot: tempRoot)
            }),
            ("SaveBackupManager: save discovery, parallel SHA-256 export/restore & path-traversal rejection", {
                try testSaveBackupExportImportAndSecurity(tempRoot: tempRoot)
            }),
            ("LaunchLogAnalyzer: multi-category triage, deduplication, home redaction & tail file read", {
                try testLaunchLogAnalyzerTriage(tempRoot: tempRoot)
            }),
            ("SupportBundleExporter: redacted archive export & customEnv secret value omission", {
                try testSupportBundleExporterPrivacy(tempRoot: tempRoot)
            }),
            ("MetalHUDConfigManager: presets, clamping/NaN guards, MTL_HUD_* env & persistence", {
                try testMetalHUDConfigPersistenceAndEnv(tempRoot: tempRoot)
            }),
            ("ConfigDiffEngine: baseline diffing, customization counts & stats-preserving reset", {
                try testConfigDiffAndBaselineReset()
            }),
            ("ShaderCacheVerifier: detects corrupt metallib/JSON/symlinks & safely quarantines", {
                try testShaderCacheVerifierAndQuarantine(tempRoot: tempRoot)
            }),
            ("ProfileBatchSync: matches games, skips customized entries, supports dry-run & overwrite", {
                try testProfileBatchSync()
            }),
            ("GameSessionAnalytics: stability tiers, median CoW clone, recency & Markdown", {
                try testGameSessionAnalytics()
            }),
            ("StorageFootprintAnalyzer: 6-category audit, symlink safety & reclamation hints", {
                try testStorageFootprintAnalyzer(tempRoot: tempRoot)
            }),
            ("LaunchEnvValidator: blocked keys, Linux/Proton hints, conflicts & secret redaction", {
                try testLaunchEnvValidator()
            }),
            ("PreflightChecker: 7-point readiness, anti-cheat detection, disk thresholds & redaction", {
                try testPreflightChecker(tempRoot: tempRoot)
            }),
            ("GameProfileRegistry: 200+ profiles, zero duplicate IDs/exes & multi-store lookup", {
                try testGameProfileRegistry200Milestone()
            }),
            ("UserProfileOverlayManager: draft, validate, upsert/remove overlay & PR snippet", {
                try testUserProfileOverlayManager(tempRoot: tempRoot)
            }),
            ("LibraryReportExporter: CSV formula-injection guard, Markdown table, analytics join & privacy", {
                try testLibraryReportExporter(tempRoot: tempRoot)
            }),
            ("GameCollectionsManager: create/rename/delete, toggle membership, prune & persistence", {
                try testGameCollectionsManager(tempRoot: tempRoot)
            }),
            ("PrefixRegistryInspector: zero-spawn user.reg/system.reg parsing, DPI, overrides & redaction", {
                try testPrefixRegistryInspector(tempRoot: tempRoot)
            }),
            ("PrefixRegistryTuner: atomic DPI, virtual desktop, DLL override, audio & CRLF/BOM preservation", {
                try testPrefixRegistryTuner(tempRoot: tempRoot)
            }),
            ("SaveBackupInspector: archive discovery, manifest streaming, SHA-256 verify & tamper detection", {
                try testSaveBackupInspector(tempRoot: tempRoot)
            }),
            ("BenchmarkHistoryStore: JSONL history, 100-entry cap, throughput vs latency trends & hardware match", {
                try testBenchmarkHistoryStore(tempRoot: tempRoot)
            }),
            ("PrefixCloneManager: atomic APFS clonefile duplication, CoW isolation, dry-run & default guard", {
                try testPrefixCloneManager(tempRoot: tempRoot)
            }),
            ("ExecutableDriftDetector: PE update drift, missing/corrupt detection, refresh & home redaction", {
                try testExecutableDriftDetector(tempRoot: tempRoot)
            }),
            ("ModLoaderDetector: BepInEx, UE4SS, ReShade conflict, WINEDLLOVERRIDES merge & redaction", {
                try testModLoaderDetector(tempRoot: tempRoot)
            }),
            ("LibraryEmptyState & LauncherStyle: collection-aware empty states, primary API & compact metadata", {
                try testLibraryEmptyStateAndCompactMetadata()
            }),
            ("StorefrontConnectionManager: HTTPS allowlist, prefix & Heroic detection, SimpleQualityPreset", {
                try testStorefrontConnectionManager(tempRoot: tempRoot)
            }),
            ("UX polish: Steam libraryfolders.vdf libraries, concentric radii, toast state, quiet-sync merge & recovery", {
                try testUXPolishLiveSyncAndSteamLibraryFolders(tempRoot: tempRoot)
            }),
            ("RemoteArtworkFetcher: HTTPS host allowlist, storesearch matching, profile AppID fallback & wide banner disk cache", {
                try testRemoteArtworkFetcherAndDiskCache(tempRoot: tempRoot)
            }),
        ]

        var passed = 0
        var failed = 0
        for (name, body) in tests {
            do {
                try body()
                passed += 1
                print("[PASS] \(name)")
            } catch {
                failed += 1
                print("[FAIL] \(name) -- \(error)")
            }
        }

        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - suiteStart) / 1_000_000.0
        print(String(format: "\nDirectMetal Swift Unit Tests: %d passed, %d failed (%.1f ms)", passed, failed, elapsedMs))
        return failed == 0 ? 0 : 1
    }

    // MARK: - 1. PEInspector Tests

    private static func testPEInspectorRejectsInvalidFiles(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("pe_invalid", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Missing file
        let missing = dir.appendingPathComponent("does_not_exist.exe")
        try expectThrows("missing file") {
            try PEInspector.inspect(exePath: missing.path)
        } verify: { err in
            if case PEInspectError.unreadableFile = err { return true }
            return false
        }

        // Empty file
        let empty = dir.appendingPathComponent("empty.exe")
        try Data().write(to: empty)
        try expectThrows("empty file") {
            try PEInspector.inspect(exePath: empty.path)
        } verify: { err in
            if case PEInspectError.invalidHeader = err { return true }
            return false
        }

        // Non-MZ file (ELF header)
        let nonMZ = dir.appendingPathComponent("non_mz.exe")
        try Data([0x7F, 0x45, 0x4C, 0x46] + [UInt8](repeating: 0, count: 124)).write(to: nonMZ)
        try expectThrows("non-MZ file") {
            try PEInspector.inspect(exePath: nonMZ.path)
        } verify: { err in
            if case PEInspectError.invalidHeader = err { return true }
            return false
        }

        // Truncated DOS header ("MZ" only)
        let truncDOS = dir.appendingPathComponent("trunc_dos.exe")
        try Data([0x4D, 0x5A]).write(to: truncDOS)
        try expectThrows("truncated DOS header") {
            try PEInspector.inspect(exePath: truncDOS.path)
        } verify: { err in
            if case PEInspectError.invalidHeader = err { return true }
            return false
        }

        // Valid MZ + e_lfanew pointing to invalid PE signature
        var badPESigData = Data(repeating: 0, count: 128)
        badPESigData.writeUInt16LE(0x5A4D, at: 0)
        badPESigData.writeUInt32LE(0x40, at: 0x3C)
        badPESigData.writeUInt32LE(0x5858_5858, at: 0x40)
        let badPESig = dir.appendingPathComponent("bad_pe_sig.exe")
        try badPESigData.write(to: badPESig)
        try expectThrows("bad PE signature") {
            try PEInspector.inspect(exePath: badPESig.path)
        } verify: { err in
            if case PEInspectError.invalidHeader = err { return true }
            return false
        }

        // Truncated COFF header (ends right after PE\0\0)
        var truncCOFFData = Data(repeating: 0, count: 0x48)
        truncCOFFData.writeUInt16LE(0x5A4D, at: 0)
        truncCOFFData.writeUInt32LE(0x40, at: 0x3C)
        truncCOFFData.writeUInt32LE(0x0000_4550, at: 0x40)
        let truncCOFF = dir.appendingPathComponent("trunc_coff.exe")
        try truncCOFFData.write(to: truncCOFF)
        try expectThrows("truncated COFF header") {
            try PEInspector.inspect(exePath: truncCOFF.path)
        } verify: { err in
            if case PEInspectError.invalidHeader = err { return true }
            return false
        }

        // Unknown optional header magic
        var badMagicData = makeSyntheticPE(is64Bit: true)
        badMagicData.writeUInt16LE(0x9999, at: 0x58)
        let badMagic = dir.appendingPathComponent("bad_magic.exe")
        try badMagicData.write(to: badMagic)
        try expectThrows("unknown optional magic") {
            try PEInspector.inspect(exePath: badMagic.path)
        } verify: { err in
            if case PEInspectError.invalidHeader = err { return true }
            return false
        }
    }

    private static func testPEInspectorPE32Plus(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("pe64", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let exe = dir.appendingPathComponent("Game64.exe")
        let peBytes = makeSyntheticPE(
            is64Bit: true,
            timeDateStamp: 0x6611_2233,
            sizeOfImage: 0x0024_0000,
            importedDLLs: ["d3d12.dll", "dxgi.dll", "KERNEL32.dll"]
        )
        try peBytes.write(to: exe)

        let p1 = try PEInspector.inspect(exePath: exe.path)
        let p2 = try PEInspector.inspect(exePath: exe.path)

        try expectEqual(p1.is64Bit, true, "PE32+ is64Bit")
        try expectEqual(p1.architecture, "x86_64", "PE32+ architecture")
        try expectEqual(p1.fileName, "Game64.exe", "PE32+ fileName")
        try expectEqual(p1.timeDateStamp, 0x6611_2233, "PE32+ timeDateStamp")
        try expectEqual(p1.sizeOfImage, 0x0024_0000, "PE32+ sizeOfImage")
        try expect(!p1.buildHash.isEmpty, "buildHash should not be empty")
        try expect(p1.buildHash.hasSuffix("_\(0x6611_2233)_\(0x0024_0000)"), "buildHash format mismatch: \(p1.buildHash)")
        try expectEqual(p1.buildHash, p2.buildHash, "buildHash must be deterministic")
        try expect(p1.detectedAPIs.contains("D3D12"), "should detect D3D12 API")
        try expect(p1.detectedAPIs.contains("DXGI"), "should detect DXGI API")
        try expectEqual(p1.importedDLLs.count, 3, "imported DLL count")
    }

    private static func testPEInspectorPE32(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("pe32", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let exe = dir.appendingPathComponent("Legacy32.exe")
        let peBytes = makeSyntheticPE(
            is64Bit: false,
            timeDateStamp: 0x4D55_6677,
            sizeOfImage: 0x0008_0000,
            importedDLLs: ["d3d9.dll"]
        )
        try peBytes.write(to: exe)

        let profile = try PEInspector.inspect(exePath: exe.path)
        try expectEqual(profile.is64Bit, false, "PE32 is64Bit")
        try expectEqual(profile.architecture, "x86", "PE32 architecture")
        try expectEqual(profile.timeDateStamp, 0x4D55_6677, "PE32 timeDateStamp")
        try expectEqual(profile.sizeOfImage, 0x0008_0000, "PE32 sizeOfImage")
        try expect(profile.detectedAPIs.contains("D3D9"), "should detect D3D9 API")
        try expect(!profile.buildHash.isEmpty, "PE32 buildHash non-empty")
    }

    private static func testPEInspectorDiskCacheAndInvalidation(tempRoot: URL, cacheFile: URL) throws {
        let fm = FileManager.default
        let dir = tempRoot.appendingPathComponent("pe_cache_test", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let exe = dir.appendingPathComponent("CachedGame.exe")

        // 1. Initial inspect writes the cache to disk
        let bytesV1 = makeSyntheticPE(is64Bit: true, timeDateStamp: 0x1111_1111, sizeOfImage: 0x0010_0000)
        try bytesV1.write(to: exe)
        let p1 = try PEInspector.inspect(exePath: exe.path)
        try expectEqual(p1.timeDateStamp, 0x1111_1111)
        try expect(fm.fileExists(atPath: cacheFile.path), "PE cache file should be written to \(cacheFile.path)")

        let cacheText = try String(contentsOf: cacheFile, encoding: .utf8)
        try expect(cacheText.contains(p1.buildHash), "disk cache JSON should persist buildHash")

        // 2. Repeat inspect hits cache cleanly
        let p1Cached = try PEInspector.inspect(exePath: exe.path)
        try expectEqual(p1Cached.buildHash, p1.buildHash, "cache hit buildHash")
        try expectEqual(p1Cached.timeDateStamp, p1.timeDateStamp, "cache hit timeDateStamp")

        // 3. Size change invalidates cache
        let bytesV2 = makeSyntheticPE(is64Bit: true, timeDateStamp: 0x2222_2222, sizeOfImage: 0x0012_0000, extraPadding: 64)
        try bytesV2.write(to: exe)
        let p2 = try PEInspector.inspect(exePath: exe.path)
        try expectEqual(p2.timeDateStamp, 0x2222_2222, "size change should invalidate cache")
        try expect(p2.buildHash != p1.buildHash, "new buildHash after size invalidation")

        // 4. Same-size mtime change invalidates cache
        let bytesV3 = makeSyntheticPE(is64Bit: true, timeDateStamp: 0x3333_3333, sizeOfImage: 0x0012_0000, extraPadding: 64)
        try expectEqual(bytesV3.count, bytesV2.count, "v3 should match v2 byte size")
        try bytesV3.write(to: exe)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: exe.path)
        let p3 = try PEInspector.inspect(exePath: exe.path)
        try expectEqual(p3.timeDateStamp, 0x3333_3333, "mtime change should invalidate cache even when size is equal")
        try expect(p3.buildHash != p2.buildHash, "new buildHash after mtime invalidation")

        // 5. Neighborhood directory change (dropping DLSS DLL) invalidates cache
        try expect(!p3.detectedUpscalers.contains("DLSS"), "DLSS should not be detected before DLL is present")
        try Data([0]).write(to: dir.appendingPathComponent("nvngx_dlss.dll"))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(20)], ofItemAtPath: dir.path)
        let p4 = try PEInspector.inspect(exePath: exe.path)
        try expect(p4.detectedUpscalers.contains("DLSS"), "dropping nvngx_dlss.dll should invalidate cache and detect DLSS")
    }

    // MARK: - 2. GameLibraryManager Tests

    private static func testGameLibraryPathAndTitleHelpers(tempRoot: URL) throws {
        let fm = FileManager.default
        let dir = tempRoot.appendingPathComponent("lib_helpers", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        // canonicalPath resolves relative segments & symlinks
        let realFile = dir.appendingPathComponent("RealGame.exe")
        try Data([0x4D, 0x5A]).write(to: realFile)
        let linkFile = dir.appendingPathComponent("LinkGame.exe")
        try fm.createSymbolicLink(at: linkFile, withDestinationURL: realFile)

        let rawWithDots = dir.path + "/./../lib_helpers/LinkGame.exe"
        let canonical = GameLibraryManager.canonicalPath(rawWithDots)
        let expectedCanonical = GameLibraryManager.canonicalPath(realFile.path)
        try expectEqual(canonical, expectedCanonical, "canonicalPath should resolve dots and symlinks")
        try expectEqual(GameLibraryManager.canonicalPath(""), "", "empty canonicalPath stays empty")

        // stableID determinism & format
        let id1 = GameLibraryManager.stableID(forCanonicalPath: "/Games/Hades/x64/Hades.exe")
        let id2 = GameLibraryManager.stableID(forCanonicalPath: "/Games/Hades/x64/Hades.exe")
        let id3 = GameLibraryManager.stableID(forCanonicalPath: "/Games/Celeste/Celeste.exe")
        try expectEqual(id1, id2, "stableID must be deterministic")
        try expectEqual(id1.count, 12, "stableID should be 12 hex chars")
        try expect(id1.allSatisfy { $0.isHexDigit && $0.isASCII }, "stableID must be ASCII hex")
        try expect(id1 != id3, "distinct paths must produce distinct stableIDs")

        // deriveTitle across layouts
        try expectEqual(
            GameLibraryManager.deriveTitle(exePath: "/Users/test/Games/Hades/x64/Hades.exe"),
            "Hades",
            "deriveTitle under Games/"
        )
        try expectEqual(
            GameLibraryManager.deriveTitle(exePath: "/prefix/drive_c/Program Files (x86)/Steam/steamapps/common/Hollow Knight/hollow_knight.exe"),
            "Hollow Knight",
            "deriveTitle under steamapps/common/"
        )
        // Unreal Engine layout with Engine/ directory
        let ueRoot = dir.appendingPathComponent("MyUnrealTitle", isDirectory: true)
        let ueBin = ueRoot.appendingPathComponent("GameProj/Binaries/Win64", isDirectory: true)
        try fm.createDirectory(at: ueBin, withIntermediateDirectories: true)
        try fm.createDirectory(at: ueRoot.appendingPathComponent("Engine", isDirectory: true), withIntermediateDirectories: true)
        try expectEqual(
            GameLibraryManager.deriveTitle(exePath: ueBin.appendingPathComponent("GameProj-Win64-Shipping.exe").path),
            "MyUnrealTitle",
            "deriveTitle for UE5 layout with Engine/"
        )

        // defaultPrefixName & launchPrefixName fallback
        try expectEqual(GameLibraryManager.defaultPrefixName(exePath: "/Games/Hades/x64/Hades.exe"), "Hades")
        try expectEqual(GameLibraryManager.defaultPrefixName(exePath: "/Games/My Game/Game.v2.exe"), "Game.v2")
        let blankPrefixEntry = GameLibraryEntry(title: "Blank", exePath: "/Games/Blank/Blank.exe", prefixName: "   ")
        try expectEqual(blankPrefixEntry.launchPrefixName, "default")
    }

    private static func testGameLibrarySplitArguments() throws {
        try expectEqual(GameLibraryManager.splitArguments(""), [], "empty args")
        try expectEqual(GameLibraryManager.splitArguments("   \t  \n "), [], "whitespace-only args")
        try expectEqual(
            GameLibraryManager.splitArguments("-fullscreen -width 1920 -height 1080"),
            ["-fullscreen", "-width", "1920", "-height", "1080"],
            "simple tokens"
        )
        try expectEqual(
            GameLibraryManager.splitArguments("--title \"Hello World\" --flag"),
            ["--title", "Hello World", "--flag"],
            "double-quoted spaces"
        )
        try expectEqual(
            GameLibraryManager.splitArguments("'C:\\Program Files\\Game' -novid"),
            ["C:\\Program Files\\Game", "-novid"],
            "single quotes preserve backslashes"
        )
        try expectEqual(
            GameLibraryManager.splitArguments("foo\\ bar \"a\\\"b\" \"\""),
            ["foo bar", "a\"b", ""],
            "escaped spaces, escaped quotes, and empty quoted arg"
        )
        try expectEqual(
            GameLibraryManager.splitArguments("pre'mid 1'\"mid 2\"post"),
            ["premid 1mid 2post"],
            "adjacent quoted and unquoted fragments"
        )
    }

    private static func testGameLibraryEntryTolerantDecoding() throws {
        // Legacy JSON missing newer fields (storeSource, storeGameID, profileID, profileNote, steamAppID, etc.)
        let legacyJSON = #"""
        {
            "exePath": "/Games/LegacyTitle/LegacyTitle.exe",
            "title": "Legacy Title",
            "prefixName": "legacy_prefix"
        }
        """#
        let legacy = try JSONDecoder().decode(GameLibraryEntry.self, from: Data(legacyJSON.utf8))
        try expectEqual(legacy.title, "Legacy Title")
        try expectEqual(legacy.prefixName, "legacy_prefix")
        try expectEqual(legacy.engine, .auto)
        try expectEqual(legacy.perfProfile, .balanced)
        try expectEqual(legacy.dx9Backend, .auto)
        try expectEqual(legacy.upscaleMode, "off")
        try expectEqual(legacy.retinaMode, true)
        try expectEqual(legacy.enableHUD, true)
        try expectEqual(legacy.enableSandbox, false)
        try expectEqual(legacy.playCount, 0)
        try expectNil(legacy.storeSource, "missing storeSource defaults to nil")
        try expectNil(legacy.profileID, "missing profileID defaults to nil")
        try expectNil(legacy.steamAppID, "missing steamAppID defaults to nil")
        try expect(!legacy.id.isEmpty, "missing id derived from exePath")

        // Forward-compat JSON with unknown enum values & integer IDs
        let futureJSON = #"""
        {
            "exePath": "/Games/Future/Future.exe",
            "engine": "quantum_cpu_99",
            "perfProfile": "ludicrous",
            "dx9Backend": "magic9",
            "steamAppID": 1145360,
            "storeSource": "GOG",
            "storeGameID": 1423049311
        }
        """#
        let future = try JSONDecoder().decode(GameLibraryEntry.self, from: Data(futureJSON.utf8))
        try expectEqual(future.engine, .auto, "unknown engine falls back to .auto")
        try expectEqual(future.perfProfile, .balanced, "unknown perfProfile falls back to .balanced")
        try expectEqual(future.dx9Backend, .auto, "unknown dx9Backend falls back to .auto")
        try expectEqual(future.steamAppID, "1145360", "numeric steamAppID decoded as String")
        try expectEqual(future.storeSource, "gog", "storeSource normalized to lowercase")
        try expectEqual(future.storeGameID, "1423049311", "numeric storeGameID decoded as String")
    }

    private static func testGameProfileRegistry(tempRoot: URL) throws {
        let emptySupport = tempRoot.appendingPathComponent("profiles_support", isDirectory: true)
        try FileManager.default.createDirectory(at: emptySupport, withIntermediateDirectories: true)

        let registry = GameProfileRegistry.load(supportRoot: emptySupport)
        try expect(
            registry.source.hasSuffix("runtime/profiles/game_profiles.json"),
            "expected registry to load runtime/profiles/game_profiles.json, got \(registry.source)"
        )
        try expect(registry.profiles.count >= 50, "expected >= 50 community game profiles, got \(registry.profiles.count)")

        // Positive matches
        let hades = try expectNotNil(
            registry.match(title: "Hades", exePath: "/Games/Hades/x64/Hades.exe", steamAppID: nil),
            "should match Hades"
        )
        try expectEqual(hades.id, "hades")
        try expectEqual(hades.isVerified, true)

        let hadesEpic = try expectNotNil(
            registry.match(title: "Unknown", exePath: "/Games/Unknown/app.exe", steamAppID: nil, storeSource: "epic", storeGameID: "Min"),
            "should match Hades by Epic AppName"
        )
        try expectEqual(hadesEpic.id, "hades")

        let reanimal = try expectNotNil(
            registry.match(title: "REANIMAL", exePath: "/Games/REANIMAL/REANIMAL.exe", steamAppID: nil),
            "should match REANIMAL"
        )
        try expectEqual(reanimal.id, "reanimal")
        try expectEqual(reanimal.perfProfile, .ultra)

        let nfs = try expectNotNil(
            registry.match(title: "Need For Speed - Hot Pursuit", exePath: "/Games/NFS/game.exe", steamAppID: nil),
            "should match Need for Speed: Hot Pursuit"
        )
        try expectEqual(nfs.id, "need-for-speed-hot-pursuit")
        try expectEqual(nfs.dx9Backend, .wined3d)

        let cp2077 = try expectNotNil(
            registry.match(title: "Cyberpunk 2077", exePath: "/Games/CP/bin/x64/Cyberpunk2077.exe", steamAppID: nil),
            "should match Cyberpunk 2077"
        )
        try expectEqual(cp2077.id, "cyberpunk-2077")
        try expectEqual(cp2077.upscaleMode, "performance")

        let cpGOG = try expectNotNil(
            registry.match(title: "Some Folder", exePath: "/Games/CP/game.exe", steamAppID: nil, storeSource: "gog", storeGameID: "1423049311"),
            "should match Cyberpunk 2077 by GOG gameId"
        )
        try expectEqual(cpGOG.id, "cyberpunk-2077")

        // Ambiguous remakes: MUST NOT match bare original titles or generic exe names
        try expectNil(
            registry.match(title: "SILENT HILL 2", exePath: "/Games/SH2/sh2pc.exe", steamAppID: nil),
            "bare 'SILENT HILL 2' must not match the 2024 remake"
        )
        try expectNil(
            registry.match(title: "Dead Space", exePath: "/Games/Dead Space/Dead Space.exe", steamAppID: nil),
            "bare 'Dead Space' must not match the 2023 remake"
        )

        // Confirm explicit remake identifiers still match
        let sh2Remake = try expectNotNil(
            registry.match(title: "SILENT HILL 2", exePath: "/Games/SH2/SHProto-Win64-Shipping.exe", steamAppID: "2124490"),
            "SILENT HILL 2 (2024) should match by Steam app ID / exe"
        )
        try expectEqual(sh2Remake.id, "silent-hill-2-remake")

        let dsRemake = try expectNotNil(
            registry.match(title: "Dead Space", exePath: "/Games/Dead Space/Dead Space.exe", steamAppID: "1693980"),
            "Dead Space (2023) should match by Steam app ID"
        )
        try expectEqual(dsRemake.id, "dead-space-remake")
    }

    private static func testGOGAndEpicScanning(tempRoot: URL) throws {
        let fm = FileManager.default
        let supportDir = tempRoot.appendingPathComponent("store_scan_support", isDirectory: true)
        let prefixesDir = tempRoot.appendingPathComponent("store_scan_prefixes", isDirectory: true)
        let prefix = prefixesDir.appendingPathComponent("store_prefix", isDirectory: true)
        let driveC = prefix.appendingPathComponent("drive_c", isDirectory: true)

        // --- GOG Galaxy fixture ---
        let gogGameDir = driveC.appendingPathComponent("GOG Games/CyberTest", isDirectory: true)
        let gogBinDir = gogGameDir.appendingPathComponent("bin/x64", isDirectory: true)
        try fm.createDirectory(at: gogBinDir, withIntermediateDirectories: true)

        let peData = makeSyntheticPE(is64Bit: true, importedDLLs: ["d3d11.dll"])
        let gogMainExe = gogBinDir.appendingPathComponent("CyberTest.exe")
        let gogUninstaller = gogGameDir.appendingPathComponent("unins000.exe")
        let gogConfigTool = gogGameDir.appendingPathComponent("config.exe")
        try peData.write(to: gogMainExe)
        try peData.write(to: gogUninstaller)
        try peData.write(to: gogConfigTool)
        try Data("PDF manual".utf8).write(to: gogGameDir.appendingPathComponent("manual.pdf"))

        let gogInfoJSON = #"""
        {
            "gameId": "123456",
            "rootGameId": "123456",
            "name": "CyberTest GOG",
            "playTasks": [
                {"path": "unins000.exe", "type": "FileTask", "category": "tool", "isPrimary": false},
                {"path": "manual.pdf", "type": "FileTask", "category": "document", "isPrimary": false},
                {"path": "https://www.gog.com", "type": "URLTask", "category": "document", "isPrimary": false},
                {"path": "config.exe", "type": "FileTask", "category": "tool", "isPrimary": false},
                {"path": "bin\\x64\\CyberTest.exe", "type": "FileTask", "category": "game", "isPrimary": true}
            ]
        }
        """#
        try Data(gogInfoJSON.utf8).write(to: gogGameDir.appendingPathComponent("goggame-123456.info"))

        // --- Epic Games Store fixture ---
        let epicManifestsDir = driveC.appendingPathComponent("ProgramData/Epic/EpicGamesLauncher/Data/Manifests", isDirectory: true)
        let epicGameDir = driveC.appendingPathComponent("Program Files/Epic Games/TestEpic", isDirectory: true)
        let epicBinDir = epicGameDir.appendingPathComponent("Binaries/Win64", isDirectory: true)
        let epicDLCDir = driveC.appendingPathComponent("Program Files/Epic Games/TestEpicDLC", isDirectory: true)
        try fm.createDirectory(at: epicManifestsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: epicBinDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: epicDLCDir, withIntermediateDirectories: true)

        let epicMainExe = epicBinDir.appendingPathComponent("TestEpic.exe")
        let epicDLCExe = epicDLCDir.appendingPathComponent("dlc_pack.exe")
        try peData.write(to: epicMainExe)
        try peData.write(to: epicDLCExe)

        let epicMainManifest = #"""
        {
            "AppName": "TestEpicApp",
            "MainGameAppName": "TestEpicApp",
            "DisplayName": "Test Epic Game",
            "InstallLocation": "C:\\Program Files\\Epic Games\\TestEpic",
            "LaunchExecutable": "Binaries\\Win64\\TestEpic.exe",
            "AppCategories": ["games"],
            "bIsIncompleteInstall": false
        }
        """#
        let epicDLCManifest = #"""
        {
            "AppName": "TestEpicDLC",
            "MainGameAppName": "TestEpicApp",
            "DisplayName": "Test Epic Expansion DLC",
            "InstallLocation": "C:\\Program Files\\Epic Games\\TestEpicDLC",
            "LaunchExecutable": "dlc_pack.exe",
            "AppCategories": ["games"],
            "bIsIncompleteInstall": false
        }
        """#
        let epicIncompleteManifest = #"""
        {
            "AppName": "IncompleteApp",
            "MainGameAppName": "IncompleteApp",
            "DisplayName": "Incomplete Epic Game",
            "InstallLocation": "C:\\Program Files\\Epic Games\\TestEpic",
            "LaunchExecutable": "Binaries\\Win64\\TestEpic.exe",
            "AppCategories": ["games"],
            "bIsIncompleteInstall": true
        }
        """#
        try Data(epicMainManifest.utf8).write(to: epicManifestsDir.appendingPathComponent("TestEpic.item"))
        try Data(epicDLCManifest.utf8).write(to: epicManifestsDir.appendingPathComponent("TestEpicDLC.item"))
        try Data(epicIncompleteManifest.utf8).write(to: epicManifestsDir.appendingPathComponent("Incomplete.item"))

        // 1. Direct StoreMetadataLocator verification
        let records = StoreMetadataLocator.storeRecords(inPrefix: prefix)
        try expectEqual(records.count, 2, "expected exactly 1 GOG and 1 Epic record (skipping DLC & incomplete)")

        let gogRec = try expectNotNil(records.first(where: { $0.source == "gog" }), "missing GOG record")
        try expectEqual(gogRec.gameID, "123456")
        try expectEqual(gogRec.title, "CyberTest GOG")
        try expectEqual(
            GameLibraryManager.canonicalPath(gogRec.exeURL?.path ?? ""),
            GameLibraryManager.canonicalPath(gogMainExe.path),
            "GOG scanner should pick primary playTasks exe and skip uninstaller/manual/tool"
        )

        let epicRec = try expectNotNil(records.first(where: { $0.source == "epic" }), "missing Epic record")
        try expectEqual(epicRec.gameID, "TestEpicApp")
        try expectEqual(epicRec.title, "Test Epic Game")
        try expectEqual(
            GameLibraryManager.canonicalPath(epicRec.exeURL?.path ?? ""),
            GameLibraryManager.canonicalPath(epicMainExe.path),
            "Epic scanner should pick LaunchExecutable"
        )

        // 2. Full GameLibraryManager.scanKnownLocations() integration
        let mgr = GameLibraryManager(supportRoot: supportDir, prefixRoot: prefixesDir)
        let scanned = mgr.scanKnownLocations()

        let scannedGOG = try expectNotNil(
            scanned.first(where: { $0.storeSource == "gog" && $0.storeGameID == "123456" }),
            "scanKnownLocations should discover GOG game"
        )
        try expectEqual(scannedGOG.title, "CyberTest GOG")
        try expectEqual(scannedGOG.exePath, GameLibraryManager.canonicalPath(gogMainExe.path))
        try expectEqual(scannedGOG.prefixName, "store_prefix")

        let scannedEpic = try expectNotNil(
            scanned.first(where: { $0.storeSource == "epic" && $0.storeGameID == "TestEpicApp" }),
            "scanKnownLocations should discover Epic game"
        )
        try expectEqual(scannedEpic.title, "Test Epic Game")
        try expectEqual(scannedEpic.exePath, GameLibraryManager.canonicalPath(epicMainExe.path))

        try expectNil(
            scanned.first(where: { $0.storeGameID == "TestEpicDLC" }),
            "scanKnownLocations must skip Epic DLC"
        )
        try expectNil(
            scanned.first(where: { $0.exePath.hasSuffix("unins000.exe") }),
            "scanKnownLocations must skip GOG uninstaller"
        )
    }

    // MARK: - 3. ControllerMappingManager Tests

    private static func testControllerPresetsAndDeadzones() throws {
        try expectEqual(ControllerPreset.allCases.count, 6, "should have 6 controller presets")

        let xbox = ControllerMappingProfile.forPreset(.xboxStandard)
        try expectEqual(xbox.preset, .xboxStandard)
        try expectEqual(xbox.isStock, true)
        try expectEqual(xbox.isIdentityMap, true)
        try expectEqual(xbox.invertRightY, false)
        try expectEqual(xbox.enableHaptics, true)

        let nintendo = ControllerMappingProfile.forPreset(.nintendoSwap)
        try expectEqual(nintendo.preset, .nintendoSwap)
        try expectEqual(nintendo.isStock, false)
        try expectEqual(nintendo.buttonMap["a"], "b")
        try expectEqual(nintendo.buttonMap["b"], "a")
        try expectEqual(nintendo.buttonMap["x"], "y")
        try expectEqual(nintendo.buttonMap["y"], "x")
        try expectEqual(nintendo.invertRightY, false)

        let dualSense = ControllerMappingProfile.forPreset(.playstationDualSense)
        try expectEqual(dualSense.preset, .playstationDualSense)
        try expectEqual(dualSense.isIdentityMap, true)
        try expectEqual(dualSense.enableHaptics, true)
        try expectEqual(dualSense.isStock, false)

        let inverted = ControllerMappingProfile.forPreset(.invertedLookY)
        try expectEqual(inverted.preset, .invertedLookY)
        try expectEqual(inverted.isIdentityMap, true)
        try expectEqual(inverted.invertRightY, true)
        try expectEqual(inverted.isStock, false)

        let flipped = ControllerMappingProfile.forPreset(.bumperTriggerSwap)
        try expectEqual(flipped.preset, .bumperTriggerSwap)
        try expectEqual(flipped.buttonMap["leftshoulder"], "lefttrigger")
        try expectEqual(flipped.buttonMap["lefttrigger"], "leftshoulder")
        try expectEqual(flipped.buttonMap["rightshoulder"], "righttrigger")
        try expectEqual(flipped.buttonMap["righttrigger"], "rightshoulder")
        try expectEqual(flipped.isStock, false)
        try expectEqual(ControllerPreset.parse("xbox"), .xboxStandard)
        try expectEqual(ControllerPreset.parse("playstation"), .playstationDualSense)
        try expectEqual(ControllerPreset.parse("flipped"), .bumperTriggerSwap)
        try expectNil(ControllerPreset.parse("nonexistent_preset"))

        let custom = ControllerMappingProfile.forPreset(.custom)
        try expectEqual(custom.preset, .custom)
        try expectEqual(custom.isStock, false)

        // Deadzone clamping
        try expectEqual(ControllerMappingProfile.clampDeadzone(-0.5), 0.0, "clamp -0.5 -> 0.0")
        try expectEqual(ControllerMappingProfile.clampDeadzone(0.9), 0.35, "clamp 0.9 -> 0.35")
        try expectEqual(ControllerMappingProfile.clampDeadzone(0.15), 0.15, "in-range deadzone preserved")
        try expectEqual(
            ControllerMappingProfile.clampDeadzone(.nan),
            ControllerMappingProfile.defaultDeadzone,
            "NaN deadzone falls back to default"
        )

        let clampedProfile = ControllerMappingProfile(
            preset: .custom,
            leftDeadzone: -0.5,
            rightDeadzone: 0.9,
            invertRightY: false,
            enableHaptics: false
        )
        try expectEqual(clampedProfile.leftDeadzone, 0.0, "init clamps leftDeadzone")
        try expectEqual(clampedProfile.rightDeadzone, 0.35, "init clamps rightDeadzone")
    }

    private static func testControllerPersistenceAndSDLConfig(profilesFile: URL) throws {
        try ControllerMappingManager.resetAll()
        defer { try? ControllerMappingManager.resetAll() }

        // 1. Stock profile emits empty env dict
        let stockEnv = ControllerMappingManager.environmentOverrides(profile: .stock, key: "default")
        try expect(stockEnv.isEmpty, "stock profile must emit empty environment dict")

        let initialResolved = ControllerMappingManager.resolvedProfile(for: "game-alpha")
        try expectEqual(initialResolved.source, "stock")
        try expectEqual(initialResolved.profile, .stock)
        try expect(ControllerMappingManager.environmentOverrides(for: "game-alpha").isEmpty, "unresolved game yields empty env")

        // 2. Set global default to nintendoSwap -> per-game inherits global
        try ControllerMappingManager.setProfile(.forPreset(.nintendoSwap), for: nil)
        try expect(FileManager.default.fileExists(atPath: profilesFile.path), "profiles file created at DIRECTMETAL_CONTROLLER_PROFILES")

        let inherited = ControllerMappingManager.resolvedProfile(for: "game-alpha")
        try expectEqual(inherited.source, "global", "game without override should inherit global default")
        try expectEqual(inherited.profile.preset, .nintendoSwap)

        let nintendoEnv = ControllerMappingManager.environmentOverrides(for: "game-alpha")
        let nintendoSDL = try expectNotNil(nintendoEnv["SDL_GAMECONTROLLERCONFIG"], "SDL_GAMECONTROLLERCONFIG missing for nintendoSwap")
        try expect(nintendoSDL.contains("a:b1,b:b0,x:b3,y:b2"), "nintendoSwap must swap a/b and x/y in SDL config")
        try expect(nintendoSDL.contains("righty:a3,"), "non-inverted righty should not have ~")
        try expectEqual(nintendoEnv["SDL_GAMECONTROLLER_USE_BUTTON_LABELS"], "0", "nintendoSwap disables SDL button label re-swap")
        let lineCount = nintendoSDL.split(separator: "\n").count
        try expectEqual(lineCount, ControllerMappingManager.knownControllers.count * 2, "USB + Bluetooth GUID line per known controller")

        // 3. Per-game override (invertedLookY) overrides global default
        try ControllerMappingManager.setProfile(.forPreset(.invertedLookY), for: "game-alpha")
        let gameOverride = ControllerMappingManager.resolvedProfile(for: "game-alpha")
        try expectEqual(gameOverride.source, "game", "explicit per-game profile should win over global")
        try expectEqual(gameOverride.profile.preset, .invertedLookY)

        let otherGame = ControllerMappingManager.resolvedProfile(for: "game-beta")
        try expectEqual(otherGame.source, "global", "other game still inherits global default")
        try expectEqual(otherGame.profile.preset, .nintendoSwap)

        let invertedEnv = ControllerMappingManager.environmentOverrides(for: "game-alpha")
        let invertedSDL = try expectNotNil(invertedEnv["SDL_GAMECONTROLLERCONFIG"], "SDL_GAMECONTROLLERCONFIG missing for invertedLookY")
        try expect(invertedSDL.contains("righty:a3~"), "invertRightY must append ~ to righty")
        try expectEqual(invertedEnv["DIRECTMETAL_CONTROLLER_INVERT_RIGHT_Y"], "1")
        try expectNil(invertedEnv["SDL_GAMECONTROLLER_USE_BUTTON_LABELS"], "non-nintendo preset should not set label override")

        // 4. Per-game stock override suppresses customized global profile
        try ControllerMappingManager.setProfile(.stock, for: "game-stock")
        let stockOverride = ControllerMappingManager.resolvedProfile(for: "game-stock")
        try expectEqual(stockOverride.source, "game", "per-game stock override must be persisted")
        try expect(ControllerMappingManager.environmentOverrides(for: "game-stock").isEmpty, "per-game stock override emits empty env")

        // 5. Reset single game -> falls back to global; resetAll deletes file cleanly
        let removed = try ControllerMappingManager.resetProfile(for: "game-alpha")
        try expectEqual(removed, true, "resetProfile should return true when entry existed")
        let removedAgain = try ControllerMappingManager.resetProfile(for: "game-alpha")
        try expectEqual(removedAgain, false, "second resetProfile should return false")
        try expectEqual(ControllerMappingManager.resolvedProfile(for: "game-alpha").source, "global")

        try ControllerMappingManager.resetAll()
        try expect(ControllerMappingManager.loadAll().isEmpty, "resetAll should clear all profiles")
        try expect(!FileManager.default.fileExists(atPath: profilesFile.path), "resetAll should remove temp profiles file")
    }

    // MARK: - 4. AppUpdater & UpdateChecker Tests

    private static func testUpdateCheckerSemver() throws {
        try expectEqual(UpdateChecker.compareVersions("1.0.0", "1.0.1"), .orderedAscending, "1.0.0 < 1.0.1")
        try expectEqual(UpdateChecker.compareVersions("1.0.1", "1.1.0"), .orderedAscending, "1.0.1 < 1.1.0")
        try expectEqual(UpdateChecker.compareVersions("1.1.0", "2.0.0"), .orderedAscending, "1.1.0 < 2.0.0")
        try expectEqual(UpdateChecker.compareVersions("2.0.0", "1.1.0"), .orderedDescending, "2.0.0 > 1.1.0")
        try expectEqual(UpdateChecker.compareVersions("v1.0.1", "1.0.1"), .orderedSame, "v1.0.1 == 1.0.1")
        try expectEqual(UpdateChecker.compareVersions("V1.0.1", "1.0.1"), .orderedSame, "V1.0.1 == 1.0.1")
        try expectEqual(UpdateChecker.compareVersions("1.2.0-beta.1", "1.2.0"), .orderedAscending, "prerelease < release")

        try expectEqual(UpdateChecker.isVersionTag("v1.2.0"), true)
        try expectEqual(UpdateChecker.isVersionTag("1.0.1"), true)
        try expectEqual(UpdateChecker.isVersionTag("conformance-bins-v0.2"), false)
        try expectEqual(UpdateChecker.isVersionTag("nightly"), false)
    }

    private static func testUpdateCheckerFixturesAndHTTPPolicy(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("updater_fixtures", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            setEnv("DIRECTMETAL_UPDATE_URL", nil)
            setEnv("DIRECTMETAL_ALLOW_INSECURE_UPDATE_HTTP", nil)
        }

        // 1. Up-to-date v1.0.1 fixture via file://
        let upToDateFile = dir.appendingPathComponent("release_1_0_1.json")
        let upToDateJSON = #"""
        {
            "tag_name": "v1.0.1",
            "html_url": "https://github.com/amoham42/DirectMetal/releases/tag/v1.0.1",
            "published_at": "2026-10-01T00:00:00Z",
            "assets": [
                {
                    "name": "DirectMetal-Lite-macOS-arm64.dmg",
                    "browser_download_url": "https://example.com/DirectMetal-Lite-macOS-arm64.dmg",
                    "size": 12345678
                }
            ]
        }
        """#
        try Data(upToDateJSON.utf8).write(to: upToDateFile)
        setEnv("DIRECTMETAL_UPDATE_URL", upToDateFile.absoluteString)

        let resCurrent = UpdateChecker.check(currentVersion: "1.0.1")
        try expectNil(resCurrent.error, "up-to-date check should have no error")
        try expectEqual(resCurrent.latestVersion, "1.0.1")
        try expectEqual(resCurrent.updateAvailable, false, "v1.0.1 vs 1.0.1 must be up-to-date")

        // 2. Newer v1.2.0 fixture via file://
        let newerFile = dir.appendingPathComponent("release_1_2_0.json")
        let newerJSON = #"""
        {
            "tag_name": "v1.2.0",
            "html_url": "https://github.com/amoham42/DirectMetal/releases/tag/v1.2.0",
            "published_at": "2026-11-01T00:00:00Z",
            "assets": [
                {
                    "name": "DirectMetal-Lite-macOS-arm64.dmg",
                    "browser_download_url": "https://example.com/DirectMetal-Lite-macOS-arm64.dmg",
                    "size": 23456789
                },
                {
                    "name": "DirectMetal-Lite-macOS-arm64.dmg.sha256",
                    "browser_download_url": "https://example.com/DirectMetal-Lite-macOS-arm64.dmg.sha256",
                    "size": 96
                }
            ]
        }
        """#
        try Data(newerJSON.utf8).write(to: newerFile)
        setEnv("DIRECTMETAL_UPDATE_URL", newerFile.absoluteString)

        let resNewer = UpdateChecker.check(currentVersion: "1.0.1")
        try expectNil(resNewer.error, "newer release check should have no error")
        try expectEqual(resNewer.latestVersion, "1.2.0")
        try expectEqual(resNewer.updateAvailable, true, "v1.2.0 > 1.0.1 should report updateAvailable")
        try expectEqual(resNewer.assetName, "DirectMetal-Lite-macOS-arm64.dmg")
        try expectEqual(resNewer.sha256URL, "https://example.com/DirectMetal-Lite-macOS-arm64.dmg.sha256")

        // 3. Release list skipping prereleases, drafts, and non-version tags
        let listFile = dir.appendingPathComponent("releases_list.json")
        let listJSON = #"""
        [
            {"tag_name": "conformance-bins-v0.2", "draft": false, "prerelease": false, "assets": []},
            {"tag_name": "v2.0.0-rc.1", "draft": false, "prerelease": true, "assets": []},
            {"tag_name": "v3.0.0", "draft": true, "prerelease": false, "assets": []},
            {"tag_name": "v1.0.1", "draft": false, "prerelease": false, "assets": []},
            {"tag_name": "v1.2.0", "draft": false, "prerelease": false, "assets": []}
        ]
        """#
        try Data(listJSON.utf8).write(to: listFile)
        setEnv("DIRECTMETAL_UPDATE_URL", listFile.absoluteString)

        let resList = UpdateChecker.check(currentVersion: "1.0.1")
        try expectNil(resList.error, "release list check should succeed")
        try expectEqual(resList.latestVersion, "1.2.0", "must skip prerelease, draft, and conformance-bins-v0.2")
        try expectEqual(resList.updateAvailable, true)

        // 4. Refuses insecure http:// URLs in both UpdateChecker and AppUpdater
        setEnv("DIRECTMETAL_UPDATE_URL", "http://example.com/releases/latest")
        let resHTTP = UpdateChecker.check(currentVersion: "1.0.1")
        try expectEqual(resHTTP.updateAvailable, false)
        let httpErr = try expectNotNil(resHTTP.error, "UpdateChecker must refuse http:// URLs")
        try expect(httpErr.lowercased().contains("refusing"), "unexpected http error: \(httpErr)")

        setEnv("DIRECTMETAL_ALLOW_INSECURE_UPDATE_HTTP", nil)
        let insecureURL = try expectNotNil(URL(string: "http://example.com/DirectMetal.dmg"))
        try expectThrows("AppUpdater must refuse http:// URL") {
            try AppUpdater.validateSourceURL(insecureURL, what: "update")
        } verify: { err in
            if case AppUpdateError.invalidURL = err { return true }
            return false
        }

        // Valid https:// and file:// URLs pass validation
        try AppUpdater.validateSourceURL(try expectNotNil(URL(string: "https://example.com/DirectMetal.dmg")), what: "update")
        try AppUpdater.validateSourceURL(newerFile, what: "update")
    }

    private static func testAppUpdaterChecksumParsing(tempRoot: URL) throws {
        let hashA = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let hashB = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"

        // "<hash>  filename" format (shasum -a 256)
        let sidecarNamed = "\(hashA.uppercased())  DirectMetal-Lite-macOS-arm64.dmg\n"
        try expectEqual(
            AppUpdater.parseChecksum(sidecarNamed, fileName: "DirectMetal-Lite-macOS-arm64.dmg"),
            hashA,
            "named sidecar should parse and lowercase digest"
        )

        // Bare "<hash>" format
        try expectEqual(
            AppUpdater.parseChecksum("  \(hashB)\n", fileName: "DirectMetal-Lite-macOS-arm64.dmg"),
            hashB,
            "bare hash sidecar should parse"
        )

        // Multi-entry SHA256SUMS selects matching filename and rejects unknown filename
        let sums = """
        # DirectMetal release checksums
        \(hashA)  DirectMetal-Lite-macOS-arm64.dmg
        \(hashB) *DirectMetal-macOS-arm64.dmg
        """
        try expectEqual(AppUpdater.parseChecksum(sums, fileName: "DirectMetal-macOS-arm64.dmg"), hashB)
        try expectNil(AppUpdater.parseChecksum(sums, fileName: "NonExistent.dmg"), "multi-entry mismatch must return nil")

        // BSD format
        let bsd = "SHA256 (DirectMetal-Lite-macOS-arm64.dmg) = \(hashA)\n"
        try expectEqual(AppUpdater.parseChecksum(bsd, fileName: "DirectMetal-Lite-macOS-arm64.dmg"), hashA)

        // Invalid checksum text
        try expectNil(AppUpdater.parseChecksum("not-a-valid-sha256  file.dmg", fileName: "file.dmg"))

        // Round-trip file:// fetchChecksum
        let shaFile = tempRoot.appendingPathComponent("test.dmg.sha256")
        try Data(sidecarNamed.utf8).write(to: shaFile)
        let fetched = try AppUpdater.fetchChecksum(from: shaFile, fileName: "DirectMetal-Lite-macOS-arm64.dmg")
        try expectEqual(fetched, hashA)
    }

    // MARK: - 5. GameArtworkManager Fuzz Safety Tests

    private static func testGameArtworkManagerFuzzSafety(tempRoot: URL) throws {
        var peInputs: [Data] = []
        var icoInputs: [Data] = []

        // Crafted edge-case PE buffers
        peInputs.append(Data())
        peInputs.append(Data([0x4D]))
        peInputs.append(Data([0x4D, 0x5A]))
        peInputs.append(Data(repeating: 0xFF, count: 64))
        peInputs.append(Data(repeating: 0x00, count: 128))

        // Huge / overflowing lfanew values
        for lfanew: UInt32 in [0, 1, 0x3C, 0x7FFF_FFFF, 0x8000_0000, 0xFFFF_FFFE, 0xFFFF_FFFF] {
            var d = Data(repeating: 0, count: 96)
            d.writeUInt16LE(0x5A4D, at: 0)
            d.writeUInt32LE(lfanew, at: 0x3C)
            peInputs.append(d)
        }

        // Valid PE header with malformed resource directory (self-loop, huge entry count, bad RVA)
        for scenario in 0..<6 {
            var d = makeSyntheticPE(is64Bit: scenario % 2 == 0, extraPadding: 512)
            let dataDirBase = 0x58 + (scenario % 2 == 0 ? 112 : 96)
            let secBase = 0x58 + (scenario % 2 == 0 ? 240 : 224)
            d.writeUInt16LE(1, at: 0x44 + 2) // 1 section
            d.writeUInt32LE(0x2000, at: dataDirBase + 2 * 8) // rsrc RVA
            d.writeUInt32LE(0x0200, at: dataDirBase + 2 * 8 + 4) // rsrc size
            d.writeUInt32LE(0x0200, at: secBase + 8)
            d.writeUInt32LE(0x2000, at: secBase + 12)
            d.writeUInt32LE(0x0200, at: secBase + 16)
            d.writeUInt32LE(0x0200, at: secBase + 20)
            switch scenario {
            case 0:
                // Self-referencing resource directory loop
                d.writeUInt16LE(0, at: 0x200 + 12)
                d.writeUInt16LE(1, at: 0x200 + 14)
                d.writeUInt32LE(3, at: 0x200 + 16) // RT_ICON
                d.writeUInt32LE(0x8000_0000, at: 0x200 + 20) // points back to offset 0
            case 1:
                // Huge entry count exceeding buffer
                d.writeUInt16LE(0xFFFF, at: 0x200 + 12)
                d.writeUInt16LE(0xFFFF, at: 0x200 + 14)
            case 2:
                // RT_ICON leaf pointing to corrupted DIB
                d.writeUInt16LE(1, at: 0x200 + 14)
                d.writeUInt32LE(3, at: 0x200 + 16)
                d.writeUInt32LE(0x8000_0020, at: 0x200 + 20)
                d.writeUInt16LE(1, at: 0x220 + 14)
                d.writeUInt32LE(1, at: 0x220 + 16)
                d.writeUInt32LE(0x8000_0040, at: 0x220 + 20)
                d.writeUInt16LE(1, at: 0x240 + 14)
                d.writeUInt32LE(0x0409, at: 0x240 + 16)
                d.writeUInt32LE(0x0000_0060, at: 0x240 + 20)
                // Data entry: RVA 0x2080, size 64
                d.writeUInt32LE(0x2080, at: 0x260)
                d.writeUInt32LE(64, at: 0x264)
                // Truncated/bogus BITMAPINFOHEADER at 0x280
                d.writeUInt32LE(40, at: 0x280)
                d.writeUInt32LE(512, at: 0x284)
                d.writeUInt32LE(1024, at: 0x288)
                d.writeUInt16LE(32, at: 0x280 + 14)
            default:
                // Huge section count / out-of-bounds resource RVA
                d.writeUInt16LE(96, at: 0x44 + 2)
                d.writeUInt32LE(0xFFFF_F000, at: dataDirBase + 2 * 8)
            }
            peInputs.append(d)
        }

        // Crafted edge-case ICO / DIB / PNG buffers
        icoInputs.append(Data())
        icoInputs.append(Data([0, 0, 1, 0, 0, 0])) // 0 entries
        icoInputs.append(Data([0, 0, 1, 0, 0xFF, 0xFF])) // 65535 entries, truncated
        // ICO with overflowing offset & size
        var icoOverflow = Data(repeating: 0, count: 64)
        icoOverflow.writeUInt16LE(1, at: 2)
        icoOverflow.writeUInt16LE(1, at: 4)
        icoOverflow.writeUInt32LE(0xFFFF_FFFF, at: 6 + 8)
        icoOverflow.writeUInt32LE(0xFFFF_FFFF, at: 6 + 12)
        icoInputs.append(icoOverflow)

        // Truncated PNG signature + bogus IHDR
        icoInputs.append(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00]))

        // Bogus DIB headers (Int32.min height, invalid bpp, huge palette, truncated XOR/AND)
        for (w, h, bpp, comp): (UInt32, UInt32, UInt16, UInt32) in [
            (16, 0x8000_0000, 32, 0),
            (1024, 2048, 32, 0),
            (32, 64, 8, 0),
            (32, 64, 32, 3),
            (16, 32, 16, 0),
            (0, 0, 32, 0),
        ] {
            var dib = Data(repeating: 0, count: 52)
            dib.writeUInt32LE(40, at: 0)
            dib.writeUInt32LE(w, at: 4)
            dib.writeUInt32LE(h, at: 8)
            dib.writeUInt16LE(bpp, at: 14)
            dib.writeUInt32LE(comp, at: 16)
            dib.writeUInt32LE(0xFFFF_FFFF, at: 32)
            icoInputs.append(dib)
        }

        // 50 deterministic pseudo-random buffers across sizes
        var rng = Xorshift64(state: 0xD1EC_7AE7_A123_4567)
        let sizes = [1, 3, 8, 16, 22, 40, 64, 96, 128, 256, 512, 1024, 4096]
        for i in 0..<50 {
            let buf = rng.randomData(count: sizes[i % sizes.count])
            peInputs.append(buf)
            icoInputs.append(buf)
        }

        try expect(peInputs.count >= 60, "expected 60+ PE fuzz buffers")
        try expect(icoInputs.count >= 60, "expected 60+ ICO fuzz buffers")

        for (idx, buf) in peInputs.enumerated() {
            try expectNil(PEIconExtractor.extractIcon(peData: buf), "malformed PE buffer #\(idx) should return nil")
        }
        for (idx, buf) in icoInputs.enumerated() {
            try expectNil(PEIconExtractor.decodeICOFile(buf), "malformed ICO buffer #\(idx) should return nil")
            try expectNil(PEIconExtractor.decodeIconImage(buf), "malformed icon image #\(idx) should return nil")
        }

        // End-to-end GameArtworkManager check on a malformed .exe and .ico on disk
        let artDir = tempRoot.appendingPathComponent("artwork_fuzz", isDirectory: true)
        try FileManager.default.createDirectory(at: artDir, withIntermediateDirectories: true)
        let badExe = artDir.appendingPathComponent("Broken.exe")
        let badICO = artDir.appendingPathComponent("Broken.ico")
        try Data([0x4D, 0x5A, 0xDE, 0xAD, 0xBE, 0xEF]).write(to: badExe)
        try icoOverflow.write(to: badICO)

        try expectNil(GameArtworkManager.decodeImageFile(at: badICO), "malformed .ico file should return nil")
        let artworkMgr = GameArtworkManager(prefixRoot: tempRoot.appendingPathComponent("prefixes", isDirectory: true))
        let entry = GameLibraryEntry(title: "Broken", exePath: badExe.path, prefixName: "broken")
        try expectNil(artworkMgr.resolveArtwork(for: entry, style: .icon), "resolveArtwork(.icon) on malformed exe must return nil")
        try expectNil(artworkMgr.resolveArtwork(for: entry, style: .banner), "resolveArtwork(.banner) on malformed exe must return nil")
    }

    // MARK: - 6. BasePrefixHydrator Tests

    private static func testBasePrefixHydratorFingerprints(tempRoot: URL, cacheRoot: URL) throws {
        let fm = FileManager.default
        let runtimeRoot = tempRoot.appendingPathComponent("hydrator_runtime", isDirectory: true)
        let dehydratedDir = runtimeRoot.appendingPathComponent(BasePrefixHydrator.dehydratedDirName, isDirectory: true)
        let fpFile = dehydratedDir.appendingPathComponent(BasePrefixHydrator.fingerprintFileName)

        // Absent dehydrated directory returns nil
        try expectNil(try BasePrefixHydrator.readFingerprint(runtimeRoot: runtimeRoot), "absent fingerprint returns nil")

        try fm.createDirectory(at: dehydratedDir, withIntermediateDirectories: true)

        // Valid ASCII fingerprints (including whitespace trimming and max 128 chars)
        let maxLenValid = String(repeating: "a", count: 128)
        for (raw, expected) in [
            ("abc123\n", "abc123"),
            ("  10.6-arm64ec_v1.2  \r\n", "10.6-arm64ec_v1.2"),
            (maxLenValid, maxLenValid),
        ] {
            try Data(raw.utf8).write(to: fpFile)
            let parsed = try BasePrefixHydrator.readFingerprint(runtimeRoot: runtimeRoot)
            try expectEqual(parsed, expected, "valid fingerprint should be accepted")
        }

        // Cache destination honors DIRECTMETAL_BASE_PREFIX_CACHE
        let dest = BasePrefixHydrator.hydratedDestination(fingerprint: "10.6-arm64ec")
        try expectEqual(dest.path, cacheRoot.appendingPathComponent("arm64ec-10.6-arm64ec").path)

        // Invalid / path-traversal fingerprints must throw invalidFingerprint
        let invalidCases: [(label: String, value: String)] = [
            ("path traversal ../escape", "../escape"),
            ("slash a/b", "a/b"),
            ("empty string", ""),
            ("whitespace only", "   \n\t "),
            ("dot", "."),
            ("double dot", ".."),
            ("over 128 chars", String(repeating: "x", count: 129)),
            ("space inside", "bad fingerprint"),
            ("shell metachar", "fp;rm-rf"),
            ("non-ASCII", "café-123"),
        ]
        for (label, badValue) in invalidCases {
            try Data(badValue.utf8).write(to: fpFile)
            try expectThrows("should reject \(label)") {
                try BasePrefixHydrator.readFingerprint(runtimeRoot: runtimeRoot)
            } verify: { err in
                if case BasePrefixHydratorError.invalidFingerprint = err { return true }
                return false
            }
        }
    }

    // MARK: - 7. RuntimeLauncher Tests

    private static func testRuntimeLauncherResourcesAndVersion() throws {
        let resources = RuntimeLauncher.resolveBundledResources()
        let confURL = try expectNotNil(
            resources.mullionConfig,
            "resolveBundledResources() should locate mullion.conf when run from repo root"
        )
        try expectEqual(confURL.lastPathComponent, "mullion.conf")
        try expect(FileManager.default.fileExists(atPath: confURL.path), "mullion.conf must exist on disk")

        let version = RuntimeLauncher.appVersion()
        try expect(!version.isEmpty, "appVersion() must not be empty")
        try expect(
            UpdateChecker.isVersionTag(version),
            "appVersion() should return a valid semver string, got '\(version)'"
        )
    }

    // MARK: - 8. Vulkan/OpenGL, Parallel Shader Cache, Playtime & Prefix Stats Tests

    private static func testPEInspectorVulkanAndOpenGL(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("pe_vk_gl", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let exe = dir.appendingPathComponent("vk_game.exe")
        let data = makeSyntheticPE(is64Bit: true, importedDLLs: ["KERNEL32.dll", "vulkan-1.dll", "opengl32.dll"])
        try data.write(to: exe)

        let prof = try PEInspector.inspect(exePath: exe.path)
        try expect(prof.detectedAPIs.contains("Vulkan"), "expected Vulkan in detectedAPIs, got \(prof.detectedAPIs)")
        try expect(prof.detectedAPIs.contains("OpenGL"), "expected OpenGL in detectedAPIs, got \(prof.detectedAPIs)")

        var entry = GameLibraryEntry(title: "VK Game", exePath: exe.path, prefixName: "vk_game")
        entry.apply(profile: prof)
        let badgeTexts = LauncherStyle.apiBadges(for: entry).map(\.text)
        try expect(badgeTexts.contains("Vulkan"), "expected Vulkan badge, got \(badgeTexts)")
        try expect(badgeTexts.contains("OpenGL"), "expected OpenGL badge, got \(badgeTexts)")
    }

    private static func testShaderCacheListPruneAndParallelRoundTrip(tempRoot: URL) throws {
        let fm = FileManager.default
        let cacheRoot = tempRoot.appendingPathComponent("shader_cache_root", isDirectory: true)
        try fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        setEnv("DIRECTMETAL_SHADER_CACHE_ROOT", cacheRoot.path)
        defer { setEnv("DIRECTMETAL_SHADER_CACHE_ROOT", nil) }

        let hostKey = RuntimeLauncher.queryHardwareInfo().cacheKey
        let currentDir = cacheRoot.appendingPathComponent("game_current_\(hostKey)", isDirectory: true)
        let staleDir = cacheRoot.appendingPathComponent("game_old_apple9_24A000", isDirectory: true)
        let genericDir = cacheRoot.appendingPathComponent("generic_unkeyed", isDirectory: true)
        for d in [currentDir, staleDir, genericDir] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        // 8 files to exercise DispatchQueue.concurrentPerform (>= 4) in exportArchive & importArchive
        for i in 0..<8 {
            try Data("compiled-metal-pso-\(i)".utf8).write(to: currentDir.appendingPathComponent("pso_\(i).metallib"))
        }
        try Data("stale-cache-payload".utf8).write(to: staleDir.appendingPathComponent("old.metallib"))
        try Data("generic-payload".utf8).write(to: genericDir.appendingPathComponent("gen.metallib"))

        let listed = ShaderCacheManager.listLocalCaches()
        try expectEqual(listed.count, 3, "expected 3 shader cache entries")
        let staleListed = try expectNotNil(listed.first(where: { $0.name == staleDir.lastPathComponent }))
        try expect(staleListed.isKnownKeyedEntry && !staleListed.matchesHostCacheKey, "stale entry should be flagged incompatible")

        let archivePath = tempRoot.appendingPathComponent("parallel_test.dmcache.tar.gz").path
        let exported = try ShaderCacheManager.exportArchive(to: archivePath, filterEntry: "game_current_")
        try expectEqual(exported.fileCount, 8, "exported archive should contain all 8 files")

        let imported = try ShaderCacheManager.importArchive(from: archivePath, allowCrossBuild: false)
        try expectEqual(imported.verifiedFiles, 8, "parallel import should verify all 8 files")

        let dryRes = try ShaderCacheManager.pruneStaleCaches(dryRun: true)
        try expectEqual(dryRes.removedEntries, [staleDir.lastPathComponent], "dry-run should target only stale entry")
        try expect(fm.fileExists(atPath: staleDir.path), "dry-run must not delete files")

        let realRes = try ShaderCacheManager.pruneStaleCaches(dryRun: false)
        try expectEqual(realRes.removedEntries, [staleDir.lastPathComponent], "prune should remove stale entry")
        try expect(!fm.fileExists(atPath: staleDir.path), "stale entry should be deleted after prune")
        try expect(fm.fileExists(atPath: currentDir.path), "current-host entry must be preserved")
        try expect(fm.fileExists(atPath: genericDir.path), "unkeyed generic entry must be preserved")
    }

    private static func testPlaytimeTrackingAndSorting(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("playtime_test", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let exeA = dir.appendingPathComponent("Alpha.exe")
        let exeB = dir.appendingPathComponent("Beta.exe")
        try makeSyntheticPE(is64Bit: true, importedDLLs: ["d3d11.dll"]).write(to: exeA)
        try makeSyntheticPE(is64Bit: true, importedDLLs: ["d3d12.dll"]).write(to: exeB)

        let mgr = GameLibraryManager(
            supportRoot: dir.appendingPathComponent("support", isDirectory: true),
            prefixRoot: dir.appendingPathComponent("prefixes", isDirectory: true)
        )
        let entryA = try mgr.addOrUpdate(exePath: exeA.path, customTitle: "Alpha")
        let entryB = try mgr.addOrUpdate(exePath: exeB.path, customTitle: "Beta")
        mgr.recordLaunch(id: entryA.id)
        mgr.recordSessionDuration(id: entryA.id, seconds: 120)
        mgr.recordLaunch(id: entryB.id)
        mgr.recordSessionDuration(id: entryB.id, seconds: 5400) // 1.5 hrs

        let loaded = mgr.load()
        let sorted = LibrarySort.mostPlayed.sorted(loaded)
        try expectEqual(sorted.first?.title, "Beta", "Most Played should rank longer playtime first")
        try expectNil(LauncherStyle.playtimeText(45), "under 60s should return nil")
        try expectEqual(LauncherStyle.playtimeText(120), "2m played")
        try expectEqual(LauncherStyle.playtimeText(5400), "1.5 hrs played")
    }

    private static func testPrefixManagerStats(tempRoot: URL) throws {
        let fm = FileManager.default
        let root = tempRoot.appendingPathComponent("prefix_stats_root", isDirectory: true)
        let p1 = root.appendingPathComponent("game_one", isDirectory: true)
        let p2 = root.appendingPathComponent("game_two", isDirectory: true)
        try fm.createDirectory(at: p1, withIntermediateDirectories: true)
        try fm.createDirectory(at: p2, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: p1.appendingPathComponent("system.reg"))
        try Data(repeating: 0x42, count: 1024).write(to: p2.appendingPathComponent("system.reg"))

        let meta = PrefixMetadata(
            createdUtc: "2026-11-27T00:00:00Z",
            basePrefix: "/tmp/base",
            gameExe: "/Games/Hades.exe",
            dxApi: "D3D11",
            shaderCacheKey: "apple7_26B131",
            cowCloneMs: 0.35
        )
        try JSONEncoder().encode(meta).write(to: p1.appendingPathComponent("directmetal_prefix.json"))

        let mgr = PrefixManager(prefixRoot: root)
        let stats = mgr.prefixStats()
        try expectEqual(stats.count, 2, "expected 2 prefix stats")
        try expectEqual(stats[0].name, "game_one", "prefixStats should sort largest first")
        try expectEqual(stats[0].gameExe, "/Games/Hades.exe")
        try expect(stats[0].sizeBytes > 4096, "game_one should include system.reg + metadata bytes")
        try expectEqual(stats[1].sizeBytes, 1024)
    }

    private static func testSteamManifestIndexCaching(tempRoot: URL) throws {
        let fm = FileManager.default
        let steamapps = tempRoot.appendingPathComponent("steam_cache_test/steamapps", isDirectory: true)
        try fm.createDirectory(at: steamapps, withIntermediateDirectories: true)
        SteamLibraryLocator.invalidateManifestCache()

        let acf1 = """
        "AppState"
        {
            "appid"        "1145360"
            "installdir"   "Hades"
        }
        """
        try Data(acf1.utf8).write(to: steamapps.appendingPathComponent("appmanifest_1145360.acf"))
        let idx1 = SteamLibraryLocator.manifestIndex(steamapps: steamapps)
        try expectEqual(idx1["hades"], "1145360")
        let idx1Hit = SteamLibraryLocator.manifestIndex(steamapps: steamapps)
        try expectEqual(idx1Hit, idx1)

        // Adding a new manifest updates the directory mtime (bump explicitly to avoid 1-tick coarseness)
        let acf2 = """
        "AppState"
        {
            "appid"        "1145350"
            "installdir"   "Hades II"
        }
        """
        try Data(acf2.utf8).write(to: steamapps.appendingPathComponent("appmanifest_1145350.acf"))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: steamapps.path)

        let idx2 = SteamLibraryLocator.manifestIndex(steamapps: steamapps)
        try expectEqual(idx2["hades"], "1145360")
        try expectEqual(idx2["hades ii"], "1145350")
    }

    private static func testSandboxProfileRendering(tempRoot: URL) throws {
        let fm = FileManager.default
        let prefixesRoot = tempRoot.appendingPathComponent("sb_prefixes", isDirectory: true)
        let targetPrefix = prefixesRoot.appendingPathComponent("game_a", isDirectory: true)
        let gameDir = tempRoot.appendingPathComponent("game \"quoted\" dir", isDirectory: true)
        let cacheDir = tempRoot.appendingPathComponent("sb_cache", isDirectory: true)
        for d in [prefixesRoot, targetPrefix, gameDir, cacheDir] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }

        // Z:\ drive output dir inference
        let inferred = DirectMetalSandbox.inferOutputDir(
            from: ["--foo", "--out", "Z:\\tmp\\dm_out"],
            explicit: nil,
            targetPrefix: targetPrefix.path
        )
        try expectEqual(inferred, "/tmp/dm_out")
        let explicit = DirectMetalSandbox.inferOutputDir(
            from: ["--out", "Z:\\ignored"],
            explicit: "/tmp/explicit_dir",
            targetPrefix: targetPrefix.path
        )
        try expectEqual(explicit, "/tmp/explicit_dir")

        // Offline Seatbelt profile rendering + quote escaping
        let sbURL = try DirectMetalSandbox.writeProfile(
            prefixesRoot: prefixesRoot.path,
            targetPrefix: targetPrefix.path,
            gameDir: gameDir.path,
            shaderCacheDir: cacheDir.path,
            outputDir: targetPrefix.path,
            allowNetwork: false
        )
        let content = try String(contentsOf: sbURL, encoding: .utf8)
        try expect(!content.contains("${TARGET_PREFIX}"), "placeholders must be substituted")
        try expect(!content.contains("${NETWORK_RULES}"), "network rules must be substituted")
        try expect(content.contains("deny network-outbound"), "offline profile must deny outbound IP")
        try expect(content.contains("game \\\"quoted\\\" dir"), "quotes in game path must be SBPL-escaped")
    }

    private static func testAttestationSignVerifyAndTamperRejection() throws {
        let nonce = "deadbeef01234567"
        let status = DirectMetalAttestation.collectStatus(targetBinaryPath: nil, sandboxActive: true)
        let bundle = try DirectMetalAttestation.generateSignedBundle(
            status: status,
            nonceHex: nonce,
            targetPid: nil
        )
        try expect(bundle.verified, "self-verification of freshly signed bundle must succeed")
        try expect(
            DirectMetalAttestation.verify(bundleJSON: bundle.json, expectedNonce: nonce),
            "valid signed attestation must verify"
        )
        try expect(
            !DirectMetalAttestation.verify(bundleJSON: bundle.json, expectedNonce: "wrong_nonce_9999"),
            "mismatched nonce must be rejected"
        )
        // Tamper with a signed field inside payload
        let tampered = bundle.json.replacingOccurrences(of: "\"sandbox_active\":true", with: "\"sandbox_active\":false")
            .replacingOccurrences(of: "\"sandbox_active\" : true", with: "\"sandbox_active\" : false")
        try expect(tampered != bundle.json, "tamper replacement should modify JSON")
        try expect(
            !DirectMetalAttestation.verify(bundleJSON: tampered, expectedNonce: nonce),
            "tampered attestation payload must fail ECDSA verification"
        )
    }

    private static func testDisplayCapabilitiesAndLibraryFilters() throws {
        let xdr = DisplayCapabilities(
            displayAvailable: true,
            displayName: "Built-in Liquid Retina XDR",
            logicalWidth: 1512,
            logicalHeight: 982,
            pixelWidth: 3024,
            pixelHeight: 1964,
            scaleFactor: 2.0,
            dpi: 192,
            refreshRateHz: 120,
            variableRefresh: true,
            edrHeadroom: 2.0,
            potentialEDRHeadroom: 16.0,
            supportsHDR: true,
            source: "appkit"
        )
        try expect(xdr.isRetina && xdr.isProMotion, "2x 120Hz should be Retina + ProMotion")
        try expectEqual(xdr.resolutionLabel, "1512×982 @2x Retina")
        try expectEqual(xdr.refreshLabel, "120 Hz ProMotion")
        try expectEqual(xdr.hdrLabel, "HDR/EDR 16.0x")

        let dx12 = GameLibraryEntry(title: "UE5 Game", exePath: "/Games/UE5/Game.exe", prefixName: "ue5", architecture: "x86_64", detectedAPIs: ["D3D12"])
        let dx9 = GameLibraryEntry(title: "Classic 32", exePath: "/Games/Old/Game.exe", prefixName: "old", architecture: "x86", detectedAPIs: ["D3D9"])
        try expect(LibraryFilter.dx12.matches(dx12) && !LibraryFilter.dx12.matches(dx9), "dx12 filter should match only D3D12")
        try expect(LibraryFilter.dx9.matches(dx9) && LibraryFilter.x86.matches(dx9), "dx9 and x86 filters should match 32-bit D3D9")
        try expect(!LibraryFilter.x86.matches(dx12), "x86 filter must not match x86_64")

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let redacted = LaunchDiagnostics.redactHome("\(home)/Games/Hades/Hades.exe")
        try expectEqual(redacted, "~/Games/Hades/Hades.exe", "home directory should redact to ~")
    }

    private static func testBuiltInBenchmarkScorecard() throws {
        let card = DirectMetalBenchmark.runAll()
        try expectEqual(card.schema, "directmetal.bench.v1")
        try expectEqual(card.metrics.count, 4, "expected 4 built-in benchmark metrics")
        let isParavirtualOrNoGPU = card.gpuName.lowercased().contains("paravirtual")
            || card.gpuName.lowercased().contains("unavailable")
            || card.gpuName.isEmpty
        for m in card.metrics {
            if m.id == "metal_uma_bandwidth" && isParavirtualOrNoGPU {
                try expect(m.value >= 0, "benchmark \(m.id) must be non-negative on headless CI VM")
            } else {
                try expect(m.value > 0, "benchmark \(m.id) should produce positive value, got \(m.value) (\(m.detail))")
            }
        }
    }

    private static func testLibraryBackupExportAndImport(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("backup_roundtrip", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let exe = dir.appendingPathComponent("BackupGame.exe")
        try makeSyntheticPE(is64Bit: true, importedDLLs: ["d3d12.dll"]).write(to: exe)

        let srcSupport = dir.appendingPathComponent("src_support", isDirectory: true)
        let dstSupport = dir.appendingPathComponent("dst_support", isDirectory: true)
        let prefixes = dir.appendingPathComponent("prefixes", isDirectory: true)
        let srcMgr = GameLibraryManager(supportRoot: srcSupport, prefixRoot: prefixes)
        var added = try srcMgr.addOrUpdate(exePath: exe.path, customTitle: "Backup Game")
        added.perfProfile = .ultra
        added.upscaleMode = "quality"
        added.totalPlaySeconds = 7200
        srcMgr.save([added])

        let ctrlProfile = ControllerMappingProfile.forPreset(.nintendoSwap)
        try ControllerMappingManager.setProfile(ctrlProfile, for: added.id)

        let backupFile = dir.appendingPathComponent("directmetal_backup.json")
        let exported = try srcMgr.exportBackup(to: backupFile)
        try expectEqual(exported.games.count, 1)
        try expectEqual(exported.controllerProfiles[added.id]?.preset, .nintendoSwap)

        // Reset controller profiles, then restore into a fresh library support dir
        try ControllerMappingManager.resetProfile(for: added.id)
        let dstMgr = GameLibraryManager(supportRoot: dstSupport, prefixRoot: prefixes)
        let summary1 = try dstMgr.importBackup(from: backupFile, overwriteExisting: false)
        try expectEqual(summary1.added, 1)
        try expectEqual(summary1.skipped, 0)
        try expect(summary1.controllerProfilesRestored >= 1, "expected controller profile restored")
        let restored = try expectNotNil(dstMgr.load().first)
        try expectEqual(restored.perfProfile, .ultra)
        try expectEqual(restored.upscaleMode, "quality")
        try expectEqual(restored.totalPlaySeconds, 7200)
        try expectEqual(ControllerMappingManager.storedProfile(for: added.id)?.preset, .nintendoSwap)

        // Second import without --overwrite must skip existing entry
        let summary2 = try dstMgr.importBackup(from: backupFile, overwriteExisting: false)
        try expectEqual(summary2.added, 0)
        try expectEqual(summary2.skipped, 1)

        // Import with --overwrite must update existing entry
        let summary3 = try dstMgr.importBackup(from: backupFile, overwriteExisting: true)
        try expectEqual(summary3.updated, 1)
    }

    private static func testFPSCapEnvironmentAndClamping() throws {
        // Entry clamping & tolerant decoding
        let eHigh = GameLibraryEntry(title: "Cap", exePath: "/Games/Cap.exe", prefixName: "cap", fpsCap: 999)
        let eNeg = GameLibraryEntry(title: "Neg", exePath: "/Games/Neg.exe", prefixName: "neg", fpsCap: -20)
        try expectEqual(eHigh.fpsCap, 360)
        try expectEqual(eNeg.fpsCap, 0)

        let uncapped = RuntimeLauncher.fpsCapEnvironmentAndConfig(fpsCap: 0, existingEnv: [:])
        try expect(uncapped.env.isEmpty && uncapped.mullionConfig.isEmpty, "0 FPS cap should emit no overrides")

        let capped = RuntimeLauncher.fpsCapEnvironmentAndConfig(fpsCap: 40, existingEnv: [:])
        try expectEqual(capped.env["DXMT_FRAME_RATE_CAP"], "40")
        try expectEqual(capped.env["DXVK_FRAME_RATE"], "40")
        try expectEqual(capped.mullionConfig, ["dxgi.maxFrameRate=40"])

        // User-exported env vars must win
        let withUser = RuntimeLauncher.fpsCapEnvironmentAndConfig(
            fpsCap: 60,
            existingEnv: ["DXVK_FRAME_RATE": "120"]
        )
        try expectNil(withUser.env["DXVK_FRAME_RATE"], "explicit user DXVK_FRAME_RATE should not be overwritten")
        try expectEqual(withUser.env["DXMT_FRAME_RATE_CAP"], "60")
        try expectEqual(withUser.mullionConfig, ["dxgi.maxFrameRate=60"])
    }

    private static func testCustomEnvParsingAndMerging() throws {
        let parsed = GameLibraryManager.parseCustomEnv(
            #"DXVK_ASYNC=1 WINEDLLOVERRIDES="version=n,b" WINEPREFIX=/evil DYLD_INSERT_LIBRARIES=/bad.dylib 123BAD=x LC_ALL=ja_JP.UTF-8"#
        )
        try expectEqual(parsed["DXVK_ASYNC"], "1")
        try expectEqual(parsed["WINEDLLOVERRIDES"], "version=n,b")
        try expectEqual(parsed["LC_ALL"], "ja_JP.UTF-8")
        try expectNil(parsed["WINEPREFIX"], "WINEPREFIX must be blocked in customEnv")
        try expectNil(parsed["DYLD_INSERT_LIBRARIES"], "DYLD_INSERT_LIBRARIES must be blocked in customEnv")
        try expectNil(parsed["123BAD"], "invalid POSIX env key must be ignored")

        var env: [String: String] = ["WINEDLLOVERRIDES": "d3d12=n"]
        RuntimeLauncher.applyCustomEnv(parsed, to: &env)
        try expectEqual(env["WINEDLLOVERRIDES"], "d3d12=n;version=n,b", "WINEDLLOVERRIDES must append rather than clobber d3d12=n")
        try expectEqual(env["DXVK_ASYNC"], "1")
        try expectEqual(env["LC_ALL"], "ja_JP.UTF-8")
    }

    private static func testWineserverPoolEffectiveWarmSeconds() throws {
        defer { setEnv("DIRECTMETAL_WARM_SERVER", nil) }
        setEnv("DIRECTMETAL_WARM_SERVER", nil)
        try expectNil(WineserverPool.effectiveWarmSeconds(nil))
        try expectNil(WineserverPool.effectiveWarmSeconds(0))
        try expectEqual(WineserverPool.effectiveWarmSeconds(90), 90)

        setEnv("DIRECTMETAL_WARM_SERVER", "1")
        try expectEqual(WineserverPool.effectiveWarmSeconds(nil), WineserverPool.defaultPersistSeconds)
        try expectNil(WineserverPool.effectiveWarmSeconds(0), "explicit 0 (--no-warm-server) must override env")

        setEnv("DIRECTMETAL_WARM_SERVER", "300")
        try expectEqual(WineserverPool.effectiveWarmSeconds(nil), 300)
        setEnv("DIRECTMETAL_WARM_SERVER", "off")
        try expectNil(WineserverPool.effectiveWarmSeconds(nil))
    }

    private static func testShaderCacheSyncFromIndexAndTamperRejection(tempRoot: URL) throws {
        let fm = FileManager.default
        let srcRoot = tempRoot.appendingPathComponent("sync_src_cache", isDirectory: true)
        let dstRoot = tempRoot.appendingPathComponent("sync_dst_cache", isDirectory: true)
        let cdnDir = tempRoot.appendingPathComponent("sync_cdn", isDirectory: true)
        for d in [srcRoot, dstRoot, cdnDir] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }

        let hw = RuntimeLauncher.queryHardwareInfo()
        let buildHash = "cafe01234567_1700000000_131072"
        let entryDir = srcRoot.appendingPathComponent("\(buildHash)_\(hw.cacheKey)", isDirectory: true)
        try fm.createDirectory(at: entryDir, withIntermediateDirectories: true)
        for i in 0..<4 {
            try Data("sync-pso-\(i)".utf8).write(to: entryDir.appendingPathComponent("pso_\(i).metallib"))
        }

        setEnv("DIRECTMETAL_SHADER_CACHE_ROOT", srcRoot.path)
        defer { setEnv("DIRECTMETAL_SHADER_CACHE_ROOT", nil) }

        let archiveName = "\(buildHash)_\(hw.cacheKey).dmcache.tar.gz"
        let archiveURL = cdnDir.appendingPathComponent(archiveName)
        let exported = try ShaderCacheManager.exportArchive(to: archiveURL.path, filterEntry: buildHash)

        // Compute outer archive SHA-256
        let archiveBytes = try Data(contentsOf: archiveURL)
        var shaCmd = Data()
        let digestHex: String = {
            // Compute via /usr/bin/shasum for independent cross-check
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
            p.arguments = ["-a", "256", archiveURL.path]
            let pipe = Pipe()
            p.standardOutput = pipe
            try? p.run()
            p.waitUntilExit()
            shaCmd = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: shaCmd, as: UTF8.self).split(separator: " ").first.map(String.init) ?? ""
        }()
        try expectEqual(digestHex.count, 64, "outer archive sha256 must be 64 hex chars")

        let validIndex = ShaderCacheIndex(
            entries: [
                ShaderCacheIndexEntry(
                    buildHash: buildHash,
                    gpuFamily: hw.gpuFamily,
                    macosBuild: hw.macosBuild,
                    title: "Sync Test Game",
                    archiveUrl: archiveName,
                    archiveSha256: digestHex,
                    archiveBytes: UInt64(archiveBytes.count),
                    fileCount: exported.fileCount,
                    updatedUtc: "2026-11-27T00:00:00Z"
                )
            ]
        )
        let indexURL = cdnDir.appendingPathComponent("index.json")
        try JSONEncoder().encode(validIndex).write(to: indexURL)

        // 1. Valid sync into clean destination cache root succeeds
        setEnv("DIRECTMETAL_SHADER_CACHE_ROOT", dstRoot.path)
        let synced = try ShaderCacheManager.syncFromIndex(
            indexSource: indexURL.path,
            buildHash: buildHash,
            allowCrossBuild: false
        )
        try expectEqual(synced.verifiedFiles, 4)
        try expect(synced.compatible, "exact host match should be compatible")

        // 2. Tampered outer archive_sha256 MUST fail before extraction
        let badIndex = ShaderCacheIndex(
            entries: [
                ShaderCacheIndexEntry(
                    buildHash: buildHash,
                    gpuFamily: hw.gpuFamily,
                    macosBuild: hw.macosBuild,
                    title: "Sync Test Game",
                    archiveUrl: archiveName,
                    archiveSha256: String(repeating: "0", count: 64),
                    archiveBytes: UInt64(archiveBytes.count),
                    fileCount: exported.fileCount,
                    updatedUtc: "2026-11-27T00:00:00Z"
                )
            ]
        )
        let badIndexURL = cdnDir.appendingPathComponent("bad_index.json")
        try JSONEncoder().encode(badIndex).write(to: badIndexURL)
        try expectThrows("mismatched outer archive_sha256 must throw checksumMismatch") {
            try ShaderCacheManager.syncFromIndex(
                indexSource: badIndexURL.path,
                buildHash: buildHash,
                allowCrossBuild: false
            )
        } verify: { err in
            if case ShaderCacheError.checksumMismatch = err { return true }
            return false
        }
    }

    private static func testFavoritesPinningAndFilter(tempRoot: URL) throws {
        // 1. Legacy JSON without isFavorite defaults to false
        let legacyJSON = #"{"exePath": "/Games/Classic/Classic.exe", "title": "Classic"}"#
        let legacy = try JSONDecoder().decode(GameLibraryEntry.self, from: Data(legacyJSON.utf8))
        try expectEqual(legacy.isFavorite, false, "missing isFavorite must default to false")

        // 2. Round-trip persistence in GameLibraryManager preserves isFavorite
        let favDir = tempRoot.appendingPathComponent("fav_lib", isDirectory: true)
        let mgr = GameLibraryManager(supportRoot: favDir)
        let pinned = GameLibraryEntry(title: "Hades", exePath: "/Games/Hades/Hades.exe", prefixName: "Hades", isFavorite: true)
        let unpinned = GameLibraryEntry(title: "Celeste", exePath: "/Games/Celeste/Celeste.exe", prefixName: "Celeste", isFavorite: false)
        mgr.save([pinned, unpinned])

        let loaded = mgr.load()
        try expectEqual(loaded.count, 2)
        let loadedHades = try expectNotNil(loaded.first(where: { $0.title == "Hades" }))
        let loadedCeleste = try expectNotNil(loaded.first(where: { $0.title == "Celeste" }))
        try expectEqual(loadedHades.isFavorite, true)
        try expectEqual(loadedCeleste.isFavorite, false)

        // 3. LibraryFilter.favorites matches only pinned entries
        let favMatches = loaded.filter(LibraryFilter.favorites.matches)
        try expectEqual(favMatches.map(\.title), ["Hades"], "Favorites filter must return only pinned games")
    }

    private static func testPrefixPruneOrphaned(tempRoot: URL) throws {
        let fm = FileManager.default
        let root = tempRoot.appendingPathComponent("prune_prefixes", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        func makePrefix(_ name: String, bytes: Int) throws {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: 0xAB, count: bytes).write(to: dir.appendingPathComponent("system.reg"))
        }

        try makePrefix("default", bytes: 128)
        try makePrefix("Hades", bytes: 256)
        try makePrefix("OldRemovedGame", bytes: 512)
        try makePrefix("StaleDemo", bytes: 1024)

        let mgr = PrefixManager(prefixRoot: root)
        let referenced: Set<String> = ["Hades"]

        // 1. Dry run reports both orphans without deleting anything
        let dry = try mgr.pruneOrphanedPrefixes(referencedNames: referenced, dryRun: true)
        try expectEqual(dry.dryRun, true)
        try expectEqual(dry.removedPrefixes, ["OldRemovedGame", "StaleDemo"])
        try expectEqual(dry.keptPrefixes, ["Hades", "default"])
        try expectEqual(dry.reclaimedBytes, 1536)
        try expectEqual(dry.reclaimedFiles, 2)
        try expectEqual(mgr.listPrefixes().count, 4, "dryRun must not delete any prefixes")

        // 2. Real prune removes only orphans, keeping default & referenced Hades
        let real = try mgr.pruneOrphanedPrefixes(referencedNames: referenced, dryRun: false)
        try expectEqual(real.dryRun, false)
        try expectEqual(real.removedPrefixes, ["OldRemovedGame", "StaleDemo"])
        try expectEqual(real.keptPrefixes, ["Hades", "default"])
        try expectEqual(mgr.listPrefixes(), ["Hades", "default"])

        // 3. Second prune is an idempotent no-op
        let again = try mgr.pruneOrphanedPrefixes(referencedNames: referenced, dryRun: false)
        try expectEqual(again.removedPrefixes, [])
        try expectEqual(again.reclaimedBytes, 0)
    }

    private static func testCommandPaletteMatcherRanking() throws {
        // Empty query returns 0
        try expectEqual(CommandPaletteMatcher.score(query: "   ", text: "Hades"), 0)
        // Non-match returns nil
        try expectNil(CommandPaletteMatcher.score(query: "zzz", text: "Hades"))

        let exact = try expectNotNil(CommandPaletteMatcher.score(query: "hades", text: "Hades"))
        let prefix = try expectNotNil(CommandPaletteMatcher.score(query: "had", text: "Hades II"))
        let boundary = try expectNotNil(CommandPaletteMatcher.score(query: "knight", text: "Hollow Knight"))
        let midSub = try expectNotNil(CommandPaletteMatcher.score(query: "low", text: "Hollow Knight"))
        let subseq = try expectNotNil(CommandPaletteMatcher.score(query: "hk", text: "Hollow Knight"))
        let camel = try expectNotNil(CommandPaletteMatcher.score(query: "metal", text: "DirectMetal"))
        let diacritic = try expectNotNil(CommandPaletteMatcher.score(query: "pokemon", text: "Pokémon Legends"))

        try expect(exact > prefix, "exact (\(exact)) should outrank prefix (\(prefix))")
        try expect(prefix > boundary, "prefix (\(prefix)) should outrank word boundary (\(boundary))")
        try expect(boundary > midSub, "word boundary (\(boundary)) should outrank mid-word substring (\(midSub))")
        try expect(midSub > subseq, "substring (\(midSub)) should outrank subsequence (\(subseq))")
        try expect(camel >= 600, "CamelCase boundary should score in boundary tier, got \(camel)")
        try expect(diacritic >= 800, "diacritic-folded prefix should score in prefix tier, got \(diacritic)")
    }

    private static func testLaunchHistoryStorePersistenceAndCap(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("history_store", isDirectory: true)
        let store = LaunchHistoryStore(supportRoot: dir)

        let okEntry = LaunchHistoryEntry(
            timestampUtc: "2026-11-27T10:00:00Z",
            gameID: "abc123",
            title: "Hades",
            exePath: "/Users/alice/Games/Hades/Hades.exe",
            prefixName: "Hades",
            requestedEngine: "auto",
            activeEngine: "arm64ec",
            exitCode: 0,
            elapsedSeconds: 42.5,
            sandboxed: true,
            cowCloneMs: 0.45,
            fpsCap: 120,
            upscaleMode: "off",
            failure: nil
        )
        let failEntry = LaunchHistoryEntry(
            timestampUtc: "2026-11-27T10:05:00Z",
            gameID: "def456",
            title: "BrokenGame",
            exePath: "/Users/alice/Games/Broken/Broken.exe",
            prefixName: "Broken",
            requestedEngine: "auto",
            activeEngine: "arm64ec",
            exitCode: nil,
            elapsedSeconds: 0.2,
            sandboxed: false,
            cowCloneMs: nil,
            fpsCap: 0,
            upscaleMode: "quality",
            failure: "Missing DLL"
        )
        try expectEqual(okEntry.succeeded, true)
        try expectEqual(failEntry.succeeded, false)

        store.append(okEntry)
        // Inject a malformed JSONL line directly to verify tolerant reading
        let corrupt = Data("not-valid-json-line\n\n".utf8)
        let fh = try FileHandle(forWritingTo: store.historyURL)
        fh.seekToEndOfFile()
        fh.write(corrupt)
        try fh.close()
        store.append(failEntry)

        let loaded = store.load(limit: 10)
        try expectEqual(loaded.count, 2, "tolerant loader must skip corrupt lines")
        try expectEqual(loaded[0].title, "BrokenGame", "newest entry must be first")
        try expectEqual(loaded[1].title, "Hades")

        let md = store.markdownReport(limit: 10, home: "/Users/alice")
        try expect(md.contains("Hades"), "markdown report should include game title")
        try expect(!md.contains("/Users/alice"), "markdown report must redact home directory")

        // Verify rolling cap trims cleanly past maxEntries
        store.clear()
        try expectEqual(store.load().count, 0)
        for idx in 1...205 {
            store.append(LaunchHistoryEntry(
                gameID: nil,
                title: "Session \(idx)",
                exePath: "/Games/S\(idx).exe",
                prefixName: "S\(idx)",
                requestedEngine: "auto",
                activeEngine: "arm64ec",
                exitCode: 0,
                elapsedSeconds: 1.0,
                sandboxed: false,
                cowCloneMs: nil,
                fpsCap: 0,
                upscaleMode: "off",
                failure: nil
            ))
        }
        let capped = store.load(limit: 250)
        try expectEqual(capped.count, LaunchHistoryStore.maxEntries, "rolling cap must trim to maxEntries")
        try expectEqual(capped.first?.title, "Session 205", "newest entry preserved after trim")
        try expectEqual(capped.last?.title, "Session 6", "oldest 5 entries trimmed")
    }

    private static func testRuntimeDownloadRetryClassification() throws {
        // Retryable HTTP statuses
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: 429, urlErrorCode: nil, truncated: false), true)
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: 502, urlErrorCode: nil, truncated: false), true)
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: 503, urlErrorCode: nil, truncated: false), true)
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: 408, urlErrorCode: nil, truncated: false), true)
        // Non-retryable client errors
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: 404, urlErrorCode: nil, truncated: false), false)
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: 403, urlErrorCode: nil, truncated: false), false)
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: 401, urlErrorCode: nil, truncated: false), false)
        // Transient network / truncated body errors
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: nil, urlErrorCode: .timedOut, truncated: false), true)
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: nil, urlErrorCode: .networkConnectionLost, truncated: false), true)
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: nil, urlErrorCode: nil, truncated: true), true)
        // Non-retryable URL errors
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: nil, urlErrorCode: .badURL, truncated: false), false)
        try expectEqual(RuntimeManager.isRetryableDownloadFailure(httpStatus: nil, urlErrorCode: .serverCertificateUntrusted, truncated: false), false)
    }

    private static func testShortcutExporterAppAndCommand(tempRoot: URL) throws {
        // 1. Filename sanitization & injection resistance
        let safe = ShortcutExporter.sanitizeFileName("../Evil:Game/Name\n$(rm -rf /)")
        try expect(!safe.contains("/"), "sanitized name must not contain /")
        try expect(!safe.contains(":"), "sanitized name must not contain :")
        try expect(!safe.hasPrefix("."), "sanitized name must not start with dot")
        try expectEqual(ShortcutExporter.sanitizeFileName("   ///...   "), "DirectMetal Game")

        // 2. POSIX single-quote escaping & XML escaping
        let quoted = ShortcutExporter.shellQuote("O'Brien $(id) `uname`")
        try expect(quoted.hasPrefix("'") && quoted.hasSuffix("'"), "shellQuote must wrap in single quotes")
        try expect(quoted.contains("'\\''"), "embedded single quotes must be escaped")
        let escapedXML = ShortcutExporter.xmlEscape("A & B <\"C\"> 'D'")
        try expectEqual(escapedXML, "A &amp; B &lt;&quot;C&quot;&gt; &apos;D&apos;")

        // 3. Export .app bundle and .command script into isolated temp dir
        let outDir = tempRoot.appendingPathComponent("shortcuts_out", isDirectory: true)
        let entry = GameLibraryEntry(
            title: "Hades: Blood & Darkness",
            exePath: "/Games/Hades/Hades.exe",
            prefixName: "Hades"
        )
        let appRes = try ShortcutExporter.exportAppBundle(
            for: entry,
            into: outDir,
            directMetalBinary: "/Applications/DirectMetal-Lite.app/Contents/MacOS/DirectMetal",
            overwrite: true
        )
        try expectEqual(appRes.format, .app)
        let appURL = URL(fileURLWithPath: appRes.outputPath)
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let launchURL = appURL.appendingPathComponent("Contents/MacOS/launch")
        try expect(FileManager.default.fileExists(atPath: plistURL.path), "Info.plist must exist")
        try expect(FileManager.default.isExecutableFile(atPath: launchURL.path), "launch script must be executable")
        let plistText = try String(contentsOf: plistURL, encoding: .utf8)
        try expect(plistText.contains("Hades Blood &amp; Darkness") || plistText.contains("Hades: Blood &amp; Darkness"),
                   "Info.plist must XML-escape game title")

        let cmdRes = try ShortcutExporter.exportCommandScript(
            for: entry,
            into: outDir,
            directMetalBinary: "/Applications/DirectMetal-Lite.app/Contents/MacOS/DirectMetal",
            overwrite: true
        )
        try expectEqual(cmdRes.format, .command)
        try expect(FileManager.default.isExecutableFile(atPath: cmdRes.outputPath), ".command script must be executable")
        let cmdBody = try String(contentsOfFile: cmdRes.outputPath, encoding: .utf8)
        try expect(cmdBody.contains("library") && cmdBody.contains(entry.id), ".command script must invoke library play <id>")
    }

    private static func testLaunchPlanInspectorDryRun(tempRoot: URL) throws {
        let pfxRoot = tempRoot.appendingPathComponent("plan_prefixes", isDirectory: true)
        let entry = GameLibraryEntry(
            title: "REANIMAL",
            exePath: "/Users/alice/Games/REANIMAL/REANIMAL.exe",
            prefixName: "REANIMAL",
            engine: .auto,
            perfProfile: .ultra,
            dx9Backend: .auto,
            upscaleMode: "quality",
            fpsCap: 60,
            retinaMode: true,
            enableHUD: true,
            enableSandbox: true,
            extraArgs: "-dx12",
            customEnv: "DXMT_LOG_LEVEL=warn WINEPREFIX=/tmp/evil DYLD_INSERT_LIBRARIES=/tmp/bad.dylib",
            architecture: "x86_64",
            detectedAPIs: ["D3D12"],
            detectedUpscalers: ["DLSS"],
            buildHash: "a1b2c3d4e5f6_1700000000_262144"
        )
        let plan = LaunchPlanInspector.inspect(entry: entry, prefixManager: PrefixManager(prefixRoot: pfxRoot))
        try expectEqual(plan.title, "REANIMAL")
        try expectEqual(plan.fpsCap, 60)
        try expectEqual(plan.sandboxEnabled, true)
        try expectEqual(plan.sanitizedCustomEnv["DXMT_LOG_LEVEL"], "warn")
        try expectNil(plan.sanitizedCustomEnv["WINEPREFIX"])
        try expect(plan.blockedCustomEnvKeys.contains("WINEPREFIX"), "blocked WINEPREFIX must be surfaced")
        try expect(plan.blockedCustomEnvKeys.contains("DYLD_INSERT_LIBRARIES"), "blocked DYLD_INSERT_LIBRARIES must be surfaced")
        try expect(!plan.prefixExists, "dry-run must NOT create prefix directory on disk")
        try expect(!FileManager.default.fileExists(atPath: pfxRoot.appendingPathComponent("REANIMAL").path), "dry-run must not create prefix dir on disk")
        let md = LaunchPlanInspector.formatMarkdown(plan, home: "/Users/alice")
        try expect(md.contains("REANIMAL"), "markdown plan must include game title")
        try expect(!md.contains("/Users/alice"), "markdown plan must redact home directory")
    }

    private static func testSaveBackupExportImportAndSecurity(tempRoot: URL) throws {
        // 1. Path safety checks
        try expectEqual(SaveBackupManager.isSafeRelativePath("steamuser/Documents/Hades/Profile1.sav"), true)
        try expectEqual(SaveBackupManager.isSafeRelativePath("../escape.sav"), false)
        try expectEqual(SaveBackupManager.isSafeRelativePath("/etc/passwd"), false)
        try expectEqual(SaveBackupManager.isSafeRelativePath("user/Documents/../../evil"), false)
        try expectEqual(SaveBackupManager.isSafeRelativePath("user\\Documents\\save.dat"), false)
        try expectEqual(SaveBackupManager.isSafeRelativePath(""), false)

        // 2. Discover & export saves while ignoring noisy Temp/Cache folders
        let fm = FileManager.default
        let pfxRoot = tempRoot.appendingPathComponent("save_prefixes", isDirectory: true)
        let srcPrefix = pfxRoot.appendingPathComponent("HadesSrc", isDirectory: true)
        let dstPrefix = pfxRoot.appendingPathComponent("HadesDst", isDirectory: true)
        let saveDir = srcPrefix.appendingPathComponent("drive_c/users/steamuser/Documents/Saved Games/Hades", isDirectory: true)
        let tempNoise = srcPrefix.appendingPathComponent("drive_c/users/steamuser/AppData/Local/Temp", isDirectory: true)
        try fm.createDirectory(at: saveDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: tempNoise, withIntermediateDirectories: true)
        try fm.createDirectory(at: dstPrefix.appendingPathComponent("drive_c/users", isDirectory: true), withIntermediateDirectories: true)

        let savePayload = Data("hades-run-42-victory-payload".utf8)
        try savePayload.write(to: saveDir.appendingPathComponent("Profile1.sav"))
        try Data("junk-temp-bytes".utf8).write(to: tempNoise.appendingPathComponent("ignore.tmp"))

        let mgr = PrefixManager(prefixRoot: pfxRoot)
        let archiveURL = tempRoot.appendingPathComponent("hades-saves.tar.gz")
        let exported = try SaveBackupManager.exportSaves(prefixName: "HadesSrc", to: archiveURL.path, prefixManager: mgr)
        try expectEqual(exported.fileCount, 1, "Temp folder files must be excluded from save export")
        try expectEqual(exported.totalPayloadBytes, UInt64(savePayload.count))
        try expectEqual(exported.manifestSha256.count, 64)

        // 3. Verified restore into a clean destination prefix
        let imported = try SaveBackupManager.importSaves(from: archiveURL.path, into: "HadesDst", prefixManager: mgr)
        try expectEqual(imported.restoredFiles, 1)
        let restoredFile = dstPrefix.appendingPathComponent("drive_c/users/steamuser/Documents/Saved Games/Hades/Profile1.sav")
        let restoredBytes = try Data(contentsOf: restoredFile)
        try expectEqual(restoredBytes, savePayload, "restored save bytes must match original exactly")
    }

    private static func testLaunchLogAnalyzerTriage(tempRoot: URL) throws {
        let sampleLog = """
        0024:err:module:import_dll Library vcruntime140.dll (which is needed by L"Z:\\\\Users\\\\alice\\\\Games\\\\Test\\\\Game.exe") not found
        0024:err:module:import_dll Library vcruntime140.dll not found
        Sandbox: wine(1234) deny(1) file-read-data /Users/alice/.ssh/id_ed25519
        DXGI_ERROR_DEVICE_REMOVED: GPU hung during frame submission
        Easy Anti-Cheat failed to initialize kernel driver
        """
        let res = LaunchLogAnalyzer.analyze(sampleLog, home: "/Users/alice")
        try expectEqual(res.highestSeverity, .error)
        let categories = Set(res.findings.map(\.category))
        try expect(categories.contains(.missingDLL), "should classify missing DLL")
        try expect(categories.contains(.sandboxDenied), "should classify Seatbelt denial")
        try expect(categories.contains(.gpuMemory), "should classify DXGI device removed")
        try expect(categories.contains(.antiCheat), "should classify Easy Anti-Cheat")
        for f in res.findings {
            try expect(!f.sampleLine.contains("/Users/alice"), "finding sampleLine must redact home directory")
            try expect(!f.remediation.isEmpty, "every finding must provide actionable remediation")
        }
        let dllFinding = try expectNotNil(res.findings.first(where: { $0.category == .missingDLL }))
        try expectEqual(dllFinding.occurrences, 2, "duplicate missing DLL lines must deduplicate with occurrences=2")

        // Verify file tail-read works cleanly on disk
        let logFile = tempRoot.appendingPathComponent("sample_launch.log")
        try Data(sampleLog.utf8).write(to: logFile)
        let fromDisk = try LaunchLogAnalyzer.analyzeFile(at: logFile.path)
        try expectEqual(fromDisk.highestSeverity, .error)
        try expect(!LaunchLogAnalyzer.formatMarkdown(fromDisk).isEmpty, "markdown formatter must emit output")
    }

    private static func testSupportBundleExporterPrivacy(tempRoot: URL) throws {
        let dir = tempRoot.appendingPathComponent("support_bundle_test", isDirectory: true)
        let libDir = dir.appendingPathComponent("lib", isDirectory: true)
        let pfxDir = dir.appendingPathComponent("pfx", isDirectory: true)
        try FileManager.default.createDirectory(at: libDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pfxDir, withIntermediateDirectories: true)

        let libMgr = GameLibraryManager(supportRoot: libDir, prefixRoot: pfxDir)
        let secretValue = "SUPER_SECRET_API_TOKEN_999"
        let entry = GameLibraryEntry(
            title: "SecretTestGame",
            exePath: "/Users/alice/Games/SecretTestGame/Game.exe",
            prefixName: "SecretPrefix",
            extraArgs: "--password=hunter2",
            customEnv: "MY_API_TOKEN=\(secretValue) DXMT_LOG=info"
        )
        libMgr.save([entry])

        let histStore = LaunchHistoryStore(supportRoot: libDir)
        histStore.append(LaunchHistoryEntry(
            gameID: entry.id,
            title: entry.title,
            exePath: entry.exePath,
            prefixName: entry.prefixName,
            requestedEngine: "auto",
            activeEngine: "arm64ec",
            exitCode: 0,
            elapsedSeconds: 12.0,
            sandboxed: true,
            cowCloneMs: 0.4,
            fpsCap: 60,
            upscaleMode: "off",
            failure: nil
        ))

        let outArchive = dir.appendingPathComponent("bundle.tar.gz")
        let res = try SupportBundleExporter.exportBundle(
            to: outArchive.path,
            libraryManager: libMgr,
            prefixManager: PrefixManager(prefixRoot: pfxDir),
            historyStore: histStore,
            home: "/Users/alice"
        )
        try expectEqual(res.schema, SupportBundleExporter.schemaID)
        try expectEqual(res.gameCount, 1)
        try expectEqual(res.historyEntryCount, 1)
        try expect(res.archiveBytes > 0, "exported tar.gz must be non-empty")

        // Unpack and verify zero secret values or raw /Users/alice paths leaked
        let unpackDir = dir.appendingPathComponent("unpacked", isDirectory: true)
        try FileManager.default.createDirectory(at: unpackDir, withIntermediateDirectories: true)
        let tarProc = Process()
        tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tarProc.arguments = ["-xzf", outArchive.path, "-C", unpackDir.path]
        try tarProc.run()
        tarProc.waitUntilExit()
        try expectEqual(tarProc.terminationStatus, 0, "support bundle archive must extract cleanly")

        let libSummary = try String(contentsOf: unpackDir.appendingPathComponent("library_summary.json"), encoding: .utf8)
        try expect(libSummary.contains("MY_API_TOKEN"), "customEnv key name should be retained")
        try expect(!libSummary.contains(secretValue), "customEnv secret value MUST NOT appear in support bundle")
        try expect(!libSummary.contains("hunter2"), "extraArgs MUST NOT appear in support bundle")
        try expect(!libSummary.contains("/Users/alice"), "raw home path MUST be redacted")

        let historyJSON = try String(contentsOf: unpackDir.appendingPathComponent("launch_history.json"), encoding: .utf8)
        try expect(!historyJSON.contains("/Users/alice"), "launch_history.json must redact home path")
    }

    private static func testMetalHUDConfigPersistenceAndEnv(tempRoot: URL) throws {
        let cfgPath = tempRoot.appendingPathComponent("hud_config_test.json")
        setEnv("DIRECTMETAL_HUD_CONFIG", cfgPath.path)
        defer { setEnv("DIRECTMETAL_HUD_CONFIG", nil) }

        // Default config when missing
        let def = MetalHUDConfigManager.load()
        try expectEqual(def, MetalHUDConfiguration.defaultConfig)

        // Clamping & NaN protection
        let clamped = MetalHUDConfiguration(
            preset: .detailed,
            alignment: .bottomLeft,
            scale: 9.5,
            opacity: .nan,
            showDXVKHudOnDX9: false
        ).normalized()
        try expectEqual(clamped.scale, 2.0, "scale > 2.0 must clamp to 2.0")
        try expectEqual(clamped.opacity, MetalHUDConfiguration.defaultConfig.opacity, "NaN opacity falls back to default")

        // Persistence round-trip & environment variable emission
        try MetalHUDConfigManager.save(clamped)
        let loaded = MetalHUDConfigManager.load()
        try expectEqual(loaded, clamped)

        let envOn = MetalHUDConfigManager.launchEnvironment(hudEnabled: true)
        try expectEqual(envOn["MTL_HUD_ENABLED"], "1")
        try expectEqual(envOn["MTL_HUD_ALIGNMENT"], "bottomleft")
        try expectNil(envOn["DXVK_HUD"], "showDXVKHudOnDX9=false must omit DXVK_HUD")

        let envOff = MetalHUDConfigManager.launchEnvironment(hudEnabled: false)
        try expectEqual(envOff["MTL_HUD_ENABLED"], "0")

        try MetalHUDConfigManager.reset()
        try expectEqual(MetalHUDConfigManager.load(), MetalHUDConfiguration.defaultConfig)
    }

    private static func testConfigDiffAndBaselineReset() throws {
        let registry = GameProfileRegistry.load()
        let hadesProfile = try expectNotNil(registry.profile(id: "hades"), "bundled Hades profile should exist")

        var entry = GameLibraryEntry(
            title: "Hades",
            exePath: "/Games/Hades/x64/Hades.exe",
            prefixName: "Hades",
            playCount: 12,
            totalPlaySeconds: 7200,
            lastPlayedUtc: "2026-11-27T12:00:00Z",
            isFavorite: true
        )
        entry.apply(gameProfile: hadesProfile)

        // Freshly seeded entry has 0 customizations vs its profile
        let cleanDiff = ConfigDiffEngine.diff(entry: entry, profile: hadesProfile)
        try expectEqual(cleanDiff.modifiedCount, 0)
        try expectEqual(cleanDiff.hasCustomizations, false)

        // Customize 3 settings
        entry.fpsCap = 120
        entry.upscaleMode = "quality"
        entry.extraArgs = "-fullscreen"
        let dirtyDiff = ConfigDiffEngine.diff(entry: entry, profile: hadesProfile)
        try expectEqual(dirtyDiff.modifiedCount, 3)
        try expectEqual(dirtyDiff.hasCustomizations, true)
        try expect(ConfigDiffEngine.formatText(dirtyDiff).contains("120"), "formatted diff should show customized FPS cap")

        // Reset restores baseline while keeping identity, playtime & favorite status
        ConfigDiffEngine.resetSettings(of: &entry, using: hadesProfile)
        try expectEqual(ConfigDiffEngine.diff(entry: entry, profile: hadesProfile).modifiedCount, 0)
        try expectEqual(entry.playCount, 12, "reset must preserve playCount")
        try expectEqual(entry.totalPlaySeconds, 7200, "reset must preserve playtime")
        try expectEqual(entry.isFavorite, true, "reset must preserve isFavorite")
        try expectEqual(entry.prefixName, "Hades", "reset must preserve prefixName")
    }

    private static func testShaderCacheVerifierAndQuarantine(tempRoot: URL) throws {
        let fm = FileManager.default
        let missingRoot = tempRoot.appendingPathComponent("missing_shader_cache", isDirectory: true)
        let missingReport = ShaderCacheVerifier.verify(cacheRoot: missingRoot)
        try expectEqual(missingReport.isHealthy, true)
        try expectEqual(missingReport.totalFilesScanned, 0)

        let cacheRoot = tempRoot.appendingPathComponent("shader_verify_root", isDirectory: true)
        let entryDir = cacheRoot.appendingPathComponent("gamehash_apple9_25G241", isDirectory: true)
        try fm.createDirectory(at: entryDir, withIntermediateDirectories: true)

        // Healthy files: single-slice MTLB, universal MTLBinaryArchive (0xCBFEBABE), SQLite DB + idle WAL/lock sidecars, DXVK cache & JSON
        var validMetallib = Data([0x4D, 0x54, 0x4C, 0x42]) // "MTLB"
        validMetallib.append(Data(repeating: 0x11, count: 60))
        try validMetallib.write(to: entryDir.appendingPathComponent("good.metallib"))
        var validFatMetallib = Data([0xCB, 0xFE, 0xBA, 0xBE, 0x00, 0x00, 0x00, 0x02])
        validFatMetallib.append(Data(repeating: 0x22, count: 56))
        try validFatMetallib.write(to: entryDir.appendingPathComponent("pipelines_400_v122_0.metallib"))
        var validSqlite = Data("SQLite format 3\0".utf8)
        validSqlite.append(Data(repeating: 0x00, count: 128))
        try validSqlite.write(to: entryDir.appendingPathComponent("shaders.db"))
        try Data().write(to: entryDir.appendingPathComponent("shaders.db-lock"))
        try Data().write(to: entryDir.appendingPathComponent("shaders.db-wal"))
        var validDxvk = Data("DXVK".utf8)
        validDxvk.append(Data(repeating: 0x0A, count: 32))
        try validDxvk.write(to: entryDir.appendingPathComponent("game.dxvk-cache"))
        try Data("{\"ok\":true}".utf8).write(to: entryDir.appendingPathComponent("meta.json"))
        try Data(repeating: 0x00, count: 10).write(to: entryDir.appendingPathComponent(".DS_Store"))

        // Corrupt files
        try Data().write(to: entryDir.appendingPathComponent("empty.metallib"))
        try Data(repeating: 0x42, count: 48).write(to: entryDir.appendingPathComponent("bad_magic.metallib"))
        try Data("{broken json".utf8).write(to: entryDir.appendingPathComponent("corrupt.json"))
        try Data(repeating: 0x00, count: 64).write(to: entryDir.appendingPathComponent("zeroed.binaryarchive"))

        // Broken symlink & symlink escape
        try fm.createSymbolicLink(
            at: entryDir.appendingPathComponent("dangling.metallib"),
            withDestinationURL: entryDir.appendingPathComponent("does_not_exist.metallib")
        )
        let outsideFile = tempRoot.appendingPathComponent("outside_secret.txt")
        try Data("keep-me-intact".utf8).write(to: outsideFile)
        try fm.createSymbolicLink(
            at: entryDir.appendingPathComponent("escape.metallib"),
            withDestinationURL: outsideFile
        )

        let report = ShaderCacheVerifier.verify(cacheRoot: cacheRoot)
        try expectEqual(report.isHealthy, false)
        try expectEqual(report.healthyFileCount, 7, "all 7 healthy shader/db/sidecar/json files should pass")
        try expectEqual(report.issues.count, 6, "expected 6 corrupt/invalid cache items")

        let kinds = Set(report.issues.map(\.kind))
        try expect(kinds.contains(.zeroByteFile), "should detect zeroByteFile")
        try expect(kinds.contains(.invalidMetallibHeader), "should detect invalidMetallibHeader")
        try expect(kinds.contains(.invalidJSON), "should detect invalidJSON")
        try expect(kinds.contains(.truncatedArchive), "should detect zero-filled binaryarchive")
        try expect(kinds.contains(.brokenSymlink), "should detect brokenSymlink")
        try expect(kinds.contains(.symlinkEscape), "should detect symlinkEscape")

        // Dry-run leaves disk untouched
        let dryResult = try ShaderCacheVerifier.quarantineCorruptFiles(report: report, cacheRoot: cacheRoot, dryRun: true)
        try expectEqual(dryResult.dryRun, true)
        try expectEqual(dryResult.movedCount, 6)
        try expect(fm.fileExists(atPath: entryDir.appendingPathComponent("empty.metallib").path), "dry-run must not move files")

        // Real quarantine moves corrupt items without touching external symlink target or healthy files
        let liveResult = try ShaderCacheVerifier.quarantineCorruptFiles(report: report, cacheRoot: cacheRoot, dryRun: false)
        try expectEqual(liveResult.dryRun, false)
        try expectEqual(liveResult.movedCount, 6)
        try expect(fm.fileExists(atPath: outsideFile.path), "quarantine must never touch external symlink target")
        try expectEqual(try String(contentsOf: outsideFile, encoding: .utf8), "keep-me-intact")
        try expect(fm.fileExists(atPath: entryDir.appendingPathComponent("good.metallib").path), "healthy metallib must stay intact")

        // Post-quarantine re-verify skips _quarantine and reports 100% healthy
        let afterReport = ShaderCacheVerifier.verify(cacheRoot: cacheRoot)
        try expectEqual(afterReport.isHealthy, true, "re-verify after quarantine should report healthy")
        try expectEqual(afterReport.healthyFileCount, 7)
        try expect(ShaderCacheVerifier.formatMarkdown(report).contains("Shader Cache Integrity"), "markdown formatter should emit header")
    }

    private static func testProfileBatchSync() throws {
        let registry = GameProfileRegistry.load()
        try expect(registry.profiles.count >= 125, "bundled profile registry should contain 125+ profiles")

        // 1. Unprofiled stock game matching newly added RimWorld (294100)
        let rimworld = GameLibraryEntry(
            title: "RimWorld",
            exePath: "/Games/RimWorld/RimWorldWin64.exe",
            prefixName: "RimWorld",
            playCount: 5,
            totalPlaySeconds: 3600,
            steamAppID: "294100",
            isFavorite: true
        )
        // 2. Customized game (user set fpsCap=90) matching Hades — must be skipped unless overwriteCustomized=true
        var customHades = GameLibraryEntry(
            title: "Hades",
            exePath: "/Games/Hades/x64/Hades.exe",
            prefixName: "Hades",
            steamAppID: "1145360"
        )
        customHades.fpsCap = 90
        // 3. Unknown indie game — noMatch
        let unknown = GameLibraryEntry(
            title: "Totally Unknown Indie Prototype 9999",
            exePath: "/Games/Unknown/Prototype9999.exe",
            prefixName: "Unknown"
        )

        // Dry-run does not mutate
        var dryLib = [rimworld, customHades, unknown]
        let dryReport = ProfileBatchSync.sync(library: &dryLib, registry: registry, overwriteCustomized: false, dryRun: true)
        try expectEqual(dryReport.dryRun, true)
        try expectEqual(dryReport.appliedCount, 1)
        try expectEqual(dryReport.skippedCustomizedCount, 1)
        try expectEqual(dryReport.unmatchedCount, 1)
        try expectNil(dryLib[0].profileID, "dry-run must not mutate library entry")

        // Live sync applies RimWorld, preserves customized Hades and user stats
        var liveLib = [rimworld, customHades, unknown]
        let liveReport = ProfileBatchSync.sync(library: &liveLib, registry: registry, overwriteCustomized: false, dryRun: false)
        try expectEqual(liveReport.appliedCount, 1)
        try expectEqual(liveReport.skippedCustomizedCount, 1)
        try expectEqual(liveLib[0].profileID, "rimworld")
        try expectEqual(liveLib[0].playCount, 5, "sync must preserve playCount")
        try expectEqual(liveLib[0].isFavorite, true, "sync must preserve isFavorite")
        try expectEqual(liveLib[1].fpsCap, 90, "customized game must be skipped by default")

        // Second pass is idempotent (.alreadyMatched)
        let secondReport = ProfileBatchSync.sync(library: &liveLib, registry: registry, overwriteCustomized: false, dryRun: false)
        try expectEqual(secondReport.appliedCount, 0)
        try expectEqual(secondReport.alreadyMatchedCount, 1)

        // Overwrite pass resets customized Hades to its community preset
        let overwriteReport = ProfileBatchSync.sync(library: &liveLib, registry: registry, overwriteCustomized: true, dryRun: false)
        try expectEqual(overwriteReport.appliedCount, 1)
        try expectEqual(liveLib[1].profileID, "hades")
        try expectEqual(liveLib[1].fpsCap, 0, "overwrite pass resets customized fpsCap to profile baseline")
        try expect(ProfileBatchSync.formatMarkdown(overwriteReport).contains("Profile Batch Sync"), "markdown output should include heading")
    }

    private static func testGameSessionAnalytics() throws {
        // Empty input produces clean zeroed summary
        let empty = GameSessionAnalytics.summarize(entries: [])
        try expectEqual(empty.totalLaunches, 0)
        try expectEqual(empty.uniqueGames, 0)
        try expectNil(empty.medianCowCloneMs)

        let entries: [LaunchHistoryEntry] = [
            LaunchHistoryEntry(
                timestampUtc: "2026-11-27T10:00:00Z",
                gameID: "hades",
                title: "Hades",
                exePath: "/Users/alice/Games/Hades.exe",
                prefixName: "Hades",
                activeEngine: "arm64ec-fex",
                exitCode: 0,
                elapsedSeconds: 1800,
                sandboxed: true,
                cowCloneMs: 0.40
            ),
            LaunchHistoryEntry(
                timestampUtc: "2026-11-27T12:00:00Z",
                gameID: "hades",
                title: "Hades",
                exePath: "/Users/alice/Games/Hades.exe",
                prefixName: "Hades",
                activeEngine: "arm64ec-fex",
                exitCode: 0,
                elapsedSeconds: 3600,
                sandboxed: true,
                cowCloneMs: 0.60
            ),
            LaunchHistoryEntry(
                timestampUtc: "2026-11-27T14:00:00Z",
                gameID: "reanimal",
                title: "REANIMAL",
                exePath: "/Users/alice/Games/REANIMAL.exe",
                prefixName: "REANIMAL",
                activeEngine: "rosetta2",
                exitCode: 1,
                elapsedSeconds: 15,
                sandboxed: false,
                cowCloneMs: 1.00,
                failure: "Crash at /Users/alice/Games/REANIMAL.exe"
            ),
        ]

        let summary = GameSessionAnalytics.summarize(entries: entries, home: "/Users/alice")
        try expectEqual(summary.totalLaunches, 3)
        try expectEqual(summary.uniqueGames, 2)
        try expectEqual(summary.successCount, 2)
        try expectEqual(summary.failureCount, 1)
        try expectEqual(summary.arm64ecLaunches, 2)
        try expectEqual(summary.rosettaLaunches, 1)
        try expectEqual(summary.sandboxedLaunches, 2)
        try expectEqual(summary.medianCowCloneMs, 0.60, "odd median of [0.40, 0.60, 1.00] is 0.60")

        let hadesStats = try expectNotNil(summary.topGames.first(where: { $0.gameID == "hades" }))
        try expectEqual(hadesStats.stabilityTier, .rockSolid)
        try expectEqual(hadesStats.medianCowCloneMs, 0.50, "even median of [0.40, 0.60] is 0.50")

        try expectEqual(summary.gamesNeedingAttention.count, 1)
        let failing = summary.gamesNeedingAttention[0]
        try expectEqual(failing.stabilityTier, .needsAttention)
        try expect(failing.lastFailure?.contains("~/Games/REANIMAL.exe") == true, "lastFailure must redact home directory")
        try expect(failing.lastFailure?.contains("/Users/alice") == false, "lastFailure must not leak raw home path")

        let md = GameSessionAnalytics.formatMarkdown(summary, home: "/Users/alice")
        try expect(md.contains("Hades"), "markdown should list top games")
        try expect(!md.contains("/Users/alice"), "markdown must redact home paths")
    }

    private static func testStorageFootprintAnalyzer(tempRoot: URL) throws {
        let fm = FileManager.default
        let support = tempRoot.appendingPathComponent("storage_support", isDirectory: true)
        let prefixes = support.appendingPathComponent("Prefixes", isDirectory: true)
        let caches = tempRoot.appendingPathComponent("storage_caches", isDirectory: true)
        let saveBackups = support.appendingPathComponent("SaveBackups", isDirectory: true)
        let runtimeDir = support.appendingPathComponent("Runtime-arm64ec", isDirectory: true)
        try fm.createDirectory(at: prefixes.appendingPathComponent("ActiveGame", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: prefixes.appendingPathComponent("OrphanGame", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: caches.appendingPathComponent("abc_apple7_26B131", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: caches.appendingPathComponent("abc_apple7_25A000", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: caches.appendingPathComponent("_quarantine/20261128", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: saveBackups, withIntermediateDirectories: true)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)

        try Data(repeating: 0x11, count: 1024).write(to: prefixes.appendingPathComponent("ActiveGame/system.reg"))
        try Data(repeating: 0x22, count: 4096).write(to: prefixes.appendingPathComponent("OrphanGame/system.reg"))
        try Data(repeating: 0x33, count: 2048).write(to: caches.appendingPathComponent("abc_apple7_26B131/pso.metallib"))
        try Data(repeating: 0x44, count: 8192).write(to: caches.appendingPathComponent("abc_apple7_25A000/stale.metallib"))
        try Data(repeating: 0x55, count: 512).write(to: caches.appendingPathComponent("_quarantine/20261128/corrupt.metallib"))
        try Data(repeating: 0x66, count: 256).write(to: saveBackups.appendingPathComponent("Hades.dmsaves.tar.gz"))
        try Data(repeating: 0x77, count: 1536).write(to: runtimeDir.appendingPathComponent("wine.bin"))
        try Data("{}".utf8).write(to: support.appendingPathComponent("library.json"))

        // Symlink pointing outside must never inflate reported disk size
        let outsideHuge = tempRoot.appendingPathComponent("outside_huge.bin")
        try Data(repeating: 0xAA, count: 65536).write(to: outsideHuge)
        try fm.createSymbolicLink(
            at: prefixes.appendingPathComponent("ActiveGame/link_out"),
            withDestinationURL: outsideHuge
        )

        let activeEntry = GameLibraryEntry(title: "Active", exePath: "/Games/Active.exe", prefixName: "ActiveGame")
        let report = StorageFootprintAnalyzer.analyze(
            supportRoot: support,
            prefixRoot: prefixes,
            shaderCacheRoot: caches,
            libraryEntries: [activeEntry],
            hostCacheKey: "apple7_26B131"
        )

        try expectEqual(report.categories.count, 6, "should report all 6 storage categories")
        try expect(report.totalBytes < 65536, "symlink target outside root must not be counted")
        try expectEqual(report.totalReclaimableBytes, 4096 + 8192 + 512, "reclaimable bytes should sum orphan prefix + stale cache + quarantine")
        try expectEqual(report.suggestions.count, 3, "should emit 3 reclamation suggestions sorted by size")
        try expectEqual(report.suggestions[0].reclaimableBytes, 8192, "largest reclaimable suggestion should sort first")

        let text = StorageFootprintAnalyzer.formatText(report, home: tempRoot.path)
        try expect(!text.contains(tempRoot.path), "formatText must redact home prefix")
        let md = StorageFootprintAnalyzer.formatMarkdown(report, home: tempRoot.path)
        try expect(md.contains("DirectMetal Storage Footprint"), "formatMarkdown should emit heading")
    }

    private static func testLaunchEnvValidator() throws {
        // Clean valid input
        let clean = LaunchEnvValidator.validate(
            customEnv: "LC_ALL=ja_JP.UTF-8 WINEDLLOVERRIDES=\"version=n,b\"",
            extraArgs: "-windowed -dx11"
        )
        try expectEqual(clean.isClean, true, "valid env & args should pass cleanly")
        try expectEqual(clean.validEnvKeyCount, 2)
        try expectEqual(clean.argCount, 2)

        // Combined edge cases: blocked key, Linux/Proton no-op, conflict, secret advisory, syntax error & Steam wrapper
        var entry = GameLibraryEntry(
            title: "TestGame",
            exePath: "/Games/TestGame.exe",
            prefixName: "TestGame",
            fpsCap: 60,
            enableHUD: true
        )
        entry.customEnv = "WINEPREFIX=/tmp/evil MANGOHUD=1 MTL_HUD_ENABLED=0 DXVK_FRAME_RATE=144 MY_API_TOKEN=super_secret_98765 BADTOKEN"
        entry.extraArgs = "gamemoderun %command% \"-unclosed"

        let report = LaunchEnvValidator.validate(entry: entry)
        try expectEqual(report.hasErrors, true, "malformed token & unclosed quote must produce error severity")
        try expectEqual(report.blockedKeyCount, 1, "WINEPREFIX must be counted as blocked")

        let categories = Set(report.issues.map(\.category))
        try expect(categories.contains(.blockedKey), "should detect blockedKey")
        try expect(categories.contains(.linuxProtonOnly), "should detect Linux/Proton MANGOHUD/gamemoderun")
        try expect(categories.contains(.conflict), "should detect HUD/FPS cap conflict")
        try expect(categories.contains(.secretAdvisory), "should flag MY_API_TOKEN as secretAdvisory")
        try expect(categories.contains(.syntaxError), "should detect BADTOKEN and unclosed quote")

        // Verify raw secret value NEVER appears in issues, text, or Markdown reports
        let text = LaunchEnvValidator.formatText(report)
        let md = LaunchEnvValidator.formatMarkdown(report)
        try expect(!text.contains("super_secret_98765"), "formatText must never echo secret values")
        try expect(!md.contains("super_secret_98765"), "formatMarkdown must never echo secret values")
        for issue in report.issues {
            try expect(!issue.message.contains("super_secret_98765"), "issue.message must never echo secret values")
            try expect(!issue.suggestion.contains("super_secret_98765"), "issue.suggestion must never echo secret values")
        }
    }

    private static func testPreflightChecker(tempRoot: URL) throws {
        let fm = FileManager.default
        let gameDir = tempRoot.appendingPathComponent("EACGame", isDirectory: true)
        let eacDir = gameDir.appendingPathComponent("EasyAntiCheat", isDirectory: true)
        try fm.createDirectory(at: eacDir, withIntermediateDirectories: true)
        let exeURL = gameDir.appendingPathComponent("EACGame.exe")
        try Data("MZ".utf8).write(to: exeURL)
        try Data("eac".utf8).write(to: eacDir.appendingPathComponent("EasyAntiCheat_EOS.exe"))

        let hw = MetalHardwareInfo(
            gpuName: "Apple M4",
            gpuFamily: "Apple9",
            macosVersion: "26.7.1",
            macosBuild: "25G241",
            cacheKey: "apple9_25G241",
            workingSetGiB: 16.0,
            hasUnifiedMemory: true,
            supportsMetal3: true,
            supportsMetal4: true,
            supportsRaytracing: true,
            supportsMetalFXSpatial: true,
            supportsMetalFXTemporal: true,
            supportsMetal4FX: true
        )
        let prefixMgr = PrefixManager(prefixRoot: tempRoot.appendingPathComponent("preflight_prefixes", isDirectory: true))

        // 1. Existing exe with EAC sibling & low disk (< 1 GiB) -> fails disk_space, warns anti_cheat
        let entry = GameLibraryEntry(
            title: "EAC Test Game",
            exePath: exeURL.path,
            prefixName: "EACGame",
            customEnv: "WINEPREFIX=/tmp/blocked"
        )
        let lowDiskReport = PreflightChecker.check(
            entry: entry,
            hardware: hw,
            prefixManager: prefixMgr,
            freeDiskBytesOverride: 512 * 1024 * 1024
        )
        try expectEqual(lowDiskReport.checks.count, 7, "preflight must emit all 7 checks")
        try expectEqual(lowDiskReport.canLaunch, false, "< 1 GiB free disk must block launch")
        let diskCheck = try expectNotNil(lowDiskReport.checks.first(where: { $0.id == "disk_space" }))
        try expectEqual(diskCheck.status, .fail)
        let acCheck = try expectNotNil(lowDiskReport.checks.first(where: { $0.id == "anti_cheat" }))
        try expectEqual(acCheck.status, .warn, "EasyAntiCheat sibling should trigger anti_cheat warning")
        let envCheck = try expectNotNil(lowDiskReport.checks.first(where: { $0.id == "custom_env" }))
        try expectEqual(envCheck.status, .warn, "blocked WINEPREFIX should trigger custom_env warning")

        // 2. Missing exe -> executable check fails
        let missingEntry = GameLibraryEntry(
            title: "Missing Game",
            exePath: tempRoot.appendingPathComponent("DoesNotExist/Game.exe").path,
            prefixName: "Missing"
        )
        let missingReport = PreflightChecker.check(
            entry: missingEntry,
            hardware: hw,
            prefixManager: prefixMgr,
            freeDiskBytesOverride: 40 * 1024 * 1024 * 1024
        )
        let exeCheck = try expectNotNil(missingReport.checks.first(where: { $0.id == "executable" }))
        try expectEqual(exeCheck.status, .fail)
        try expectEqual(missingReport.canLaunch, false)

        // 3. Home path redaction in text & Markdown formatters
        let text = PreflightChecker.formatText(lowDiskReport, home: tempRoot.path)
        let md = PreflightChecker.formatMarkdown(lowDiskReport, home: tempRoot.path)
        try expect(!text.contains(tempRoot.path), "formatText must redact home paths")
        try expect(!md.contains(tempRoot.path), "formatMarkdown must redact home paths")
        try expect(md.contains("Pre-Flight Readiness"), "formatMarkdown should emit heading")
    }

    private static func testGameProfileRegistry200Milestone() throws {
        let registry = GameProfileRegistry.load()
        try expect(registry.profiles.count >= 200, "bundled profile registry should contain 200+ profiles, got \(registry.profiles.count)")

        var seenIDs: Set<String> = []
        var seenSteamIDs: Set<String> = []
        for profile in registry.profiles {
            try expect(seenIDs.insert(profile.id).inserted, "duplicate profile id: \(profile.id)")
            for sid in profile.steamAppIds {
                try expect(seenSteamIDs.insert(sid).inserted, "duplicate steamAppId \(sid) in \(profile.id)")
            }
        }

        // Verify newly added milestone titles match deterministically by Steam App ID and exe name
        let aoe2 = registry.match(title: "Age of Empires II: DE", exePath: "/Games/AoE2DE/AoE2DE_s.exe", steamAppID: "813780")
        try expectEqual(aoe2?.id, "age-of-empires-2-definitive-edition")
        let dave = registry.match(title: "Dave the Diver", exePath: "/Games/Dave/DaveTheDiver.exe", steamAppID: nil)
        try expectEqual(dave?.id, "dave-the-diver")
    }

    private static func testUserProfileOverlayManager(tempRoot: URL) throws {
        try expectEqual(UserProfileOverlayManager.slugify("Pokémon: Café Remix! 2026"), "pokemon-cafe-remix-2026")

        let entry = GameLibraryEntry(
            title: "Indie Space Sim",
            exePath: "/Games/IndieSpaceSim/SpaceSim64.exe",
            prefixName: "IndieSpaceSim",
            perfProfile: .ultra,
            upscaleMode: "quality",
            retinaMode: true,
            enableHUD: false,
            enableSandbox: true,
            steamAppID: "9876543"
        )
        let drafted = UserProfileOverlayManager.draftProfile(
            from: entry,
            notes: "Runs smoothly on Apple Silicon via DirectMetal D3D11 with MetalFX quality."
        )
        try expectEqual(drafted.id, "indie-space-sim")
        try expectEqual(drafted.status, "preset")
        try expectEqual(drafted.verifiedOn, ["preset"])
        try expectEqual(UserProfileOverlayManager.validate(drafted), [], "drafted profile must pass schema validation")

        // Dishonest hardware verification & generic exe rejection
        let badProfile = GameProfile(
            id: "BAD_ID",
            title: "Bad",
            matchTitles: [],
            matchExeNames: ["launcher.exe"],
            steamAppIds: ["not-numeric"],
            perfProfile: .balanced,
            dx9Backend: .auto,
            upscaleMode: "invalid_mode",
            retinaMode: true,
            enableHUD: false,
            enableSandbox: false,
            status: "playable",
            notes: "short",
            verifiedOn: ["preset"],
            gameEngine: nil,
            stores: ["standalone"],
            gogGameIds: [],
            epicAppNames: []
        )
        let errs = UserProfileOverlayManager.validate(badProfile)
        try expect(errs.count >= 5, "invalid profile should trigger multiple schema hygiene errors, got \(errs.count)")

        // Upsert, reload, exportPRSnippet & remove round-trip
        let overlayURL = tempRoot.appendingPathComponent("user_overlay/game_profiles.json")
        let doc1 = try UserProfileOverlayManager.upsert(drafted, at: overlayURL)
        try expectEqual(doc1.profiles.count, 1)
        let reloaded = try UserProfileOverlayManager.loadOverlay(from: overlayURL)
        try expectEqual(reloaded.profiles.first?.id, "indie-space-sim")

        let prSnippet = try UserProfileOverlayManager.exportPRSnippet(drafted)
        try expect(prSnippet.contains("\"indie-space-sim\""), "PR snippet should emit validated profile JSON")

        let doc2 = try UserProfileOverlayManager.remove(id: "indie-space-sim", at: overlayURL)
        try expectEqual(doc2.profiles.count, 0)
    }

    private static func testLibraryReportExporter(tempRoot: URL) throws {
        var g1 = GameLibraryEntry(
            title: "Hades",
            exePath: "/Users/secretuser/Games/Hades/x64/Hades.exe",
            prefixName: "Hades",
            perfProfile: .ultra,
            playCount: 10,
            totalPlaySeconds: 7200,
            profileID: "hades",
            isFavorite: true
        )
        g1.customEnv = "MY_TOKEN=very_secret_value_123"
        let g2 = GameLibraryEntry(
            title: "=CMD|' /C calc'!A0, \"Quoted\"",
            exePath: "/Users/secretuser/Games/Evil/Evil.exe",
            prefixName: "Evil",
            playCount: 1,
            totalPlaySeconds: 60
        )
        let history = [
            LaunchHistoryEntry(gameID: g1.id, title: "Hades", exePath: g1.exePath, prefixName: "Hades", exitCode: 0, elapsedSeconds: 3600),
            LaunchHistoryEntry(gameID: g1.id, title: "Hades", exePath: g1.exePath, prefixName: "Hades", exitCode: 0, elapsedSeconds: 3600),
        ]

        let report = LibraryReportExporter.buildReport(library: [g2, g1], history: history, sort: .mostPlayed)
        try expectEqual(report.totalGames, 2)
        try expectEqual(report.favoriteCount, 1)
        try expectEqual(report.profiledCount, 1)
        try expectEqual(report.rows[0].title, "Hades", "mostPlayed sort puts Hades first")
        try expectEqual(report.rows[0].stabilityTier, "Rock Solid")
        try expectEqual(report.rows[1].stabilityTier, "Untested")

        let csv = LibraryReportExporter.formatCSV(report)
        try expect(csv.contains("'=CMD"), "CSV must neutralize leading '=' formula injection")
        try expect(!csv.contains("secretuser"), "CSV must omit exePath / username")
        try expect(!csv.contains("very_secret_value_123"), "CSV must omit customEnv secrets")

        let md = LibraryReportExporter.formatMarkdown(report)
        try expect(md.contains("\\|"), "Markdown must escape pipe characters in game titles")
        try expect(!md.contains("secretuser"), "Markdown must omit exePath / username")

        let outURL = tempRoot.appendingPathComponent("reports/library.csv")
        let written = try LibraryReportExporter.writeReport(report, format: .csv, to: outURL.path)
        try expectEqual(try String(contentsOf: written, encoding: .utf8), csv)
    }

    private static func testGameCollectionsManager(tempRoot: URL) throws {
        let support = tempRoot.appendingPathComponent("collections_support", isDirectory: true)
        let mgr = GameCollectionsManager(supportRoot: support)
        try expectEqual(mgr.load().collections.count, 0, "fresh collections store should be empty")

        let rpg = try mgr.createCollection(name: "Cozy RPGs", symbolName: "sparkles", accentColor: .purple)
        try expectEqual(rpg.id, "cozy-rpgs")
        try expectEqual(rpg.accentColor, .purple)

        let g1 = GameLibraryEntry(title: "Hades", exePath: "/Games/Hades/Hades.exe", prefixName: "Hades")
        let g2 = GameLibraryEntry(title: "Disco Elysium", exePath: "/Games/Disco/Disco.exe", prefixName: "Disco")

        let afterAdd = try mgr.addGame(g1.id, to: rpg.id)
        try expectEqual(afterAdd.gameIDs, [g1.id])
        // Adding duplicate is idempotent
        try expectEqual(try mgr.addGame(g1.id, to: rpg.id).gameIDs, [g1.id])

        let toggled = try mgr.toggleGame(g2.id, in: rpg.id)
        try expectEqual(toggled.isMember, true)
        try expectEqual(toggled.collection.gameIDs, [g1.id, g2.id])
        try expectEqual(mgr.collections(containing: g1.id).map(\.id), [rpg.id])
        try expectEqual(mgr.games(in: rpg.id, from: [g1, g2]).map(\.title), ["Hades", "Disco Elysium"])

        let renamed = try mgr.renameCollection(id: rpg.id, to: "Top RPGs")
        try expectEqual(renamed.name, "Top RPGs")

        // Prune removes memberships for games no longer in the library
        let pruned = try mgr.pruneMissingGames(validGameIDs: [g1.id])
        try expectEqual(pruned, 1)
        try expectEqual(mgr.load().collections.first?.gameIDs, [g1.id])

        let formatted = GameCollectionsManager.formatText(mgr.load(), library: [g1])
        try expect(formatted.contains("Top RPGs"), "formatText should display collection name")

        try mgr.deleteCollection(id: rpg.id)
        try expectEqual(mgr.load().collections.count, 0)
    }

    private static func testPrefixRegistryInspector(tempRoot: URL) throws {
        let fm = FileManager.default
        let prefixDir = tempRoot.appendingPathComponent("reg_inspect_prefix", isDirectory: true)
        try fm.createDirectory(at: prefixDir, withIntermediateDirectories: true)

        // Missing registry files should throw missingRegistryFiles
        var caughtMissing = false
        do {
            _ = try PrefixRegistryInspector.inspect(prefixURL: prefixDir, prefixName: "EmptyPrefix")
        } catch PrefixRegistryError.missingRegistryFiles {
            caughtMissing = true
        }
        try expectEqual(caughtMissing, true, "empty prefix should throw missingRegistryFiles")

        // Write synthetic system.reg and user.reg with CRLF, BOM, timestamps, #time=, multi-line hex, & overrides
        let systemReg = """
        WINE REGISTRY Version 2\r
        ;; All keys relative to \\\\Machine\r
        #arch=win64\r
        \r
        [Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion] 1732700000\r
        #time=1db400000000000\r
        "ProductName"="Microsoft Windows 10"\r
        "CurrentVersion"="6.3"\r
        \r
        [Software\\\\Wine\\\\DllOverrides] 1732700001\r
        "d3d12"="native"\r
        "dxgi"="builtin"\r
        """
        var userData = Data([0xEF, 0xBB, 0xBF])
        let userReg = """
        WINE REGISTRY Version 2
        [Software\\\\Wine] 1732700002
        "Version"="win11"

        [Control Panel\\\\Desktop] 1732700003
        "LogPixels"=dword:000000c0
        "BinaryBlob"=hex:01,02,03,\\
          04,05,06

        [Software\\\\Wine\\\\Explorer] 1732700004
        "Desktop"="MainDesk"

        [Software\\\\Wine\\\\Explorer\\\\Desktops] 1732700005
        "MainDesk"="2560x1440"

        [Software\\\\Wine\\\\Drivers] 1732700006
        "Audio"="coreaudio"

        [Software\\\\Wine\\\\DllOverrides] 1732700007
        "DXGI"="native,builtin"
        "d3d11"="native"
        """
        userData.append(Data(userReg.utf8))
        try Data(systemReg.utf8).write(to: prefixDir.appendingPathComponent("system.reg"))
        try userData.write(to: prefixDir.appendingPathComponent("user.reg"))

        let summary = try PrefixRegistryInspector.inspect(prefixURL: prefixDir, prefixName: "Hades")
        try expectEqual(summary.prefixName, "Hades")
        try expectEqual(summary.hasSystemReg, true)
        try expectEqual(summary.hasUserReg, true)
        try expectEqual(summary.windowsVersion, "win11", "user.reg Version should take precedence over system.reg ProductName")
        try expectEqual(summary.logPixelsDPI, 192, "0x000000c0 should decode as 192 DPI (Retina 2x)")
        try expectEqual(summary.virtualDesktopName, "MainDesk")
        try expectEqual(summary.virtualDesktopResolution, "2560x1440")
        try expectEqual(summary.audioDriver, "coreaudio")
        try expectEqual(summary.dllOverrides["d3d12"], "native")
        try expectEqual(summary.dllOverrides["d3d11"], "native")
        try expectEqual(summary.dllOverrides["DXGI"], "native,builtin", "user.reg DXGI override should replace system.reg dxgi case-insensitively")
        try expectEqual(summary.dllOverrides.count, 3)
        try expect(summary.warnings.isEmpty, "clean synthetic prefix should emit 0 warnings")

        let text = PrefixRegistryInspector.formatText(summary, home: tempRoot.path)
        try expect(text.contains("win11") && text.contains("192 DPI"), "text report should include Windows version and DPI")
        try expect(!text.contains(tempRoot.path), "text report should redact home directory")
        let md = PrefixRegistryInspector.formatMarkdown(summary, home: tempRoot.path)
        try expect(md.contains("| Field | Value |") && md.contains("| DLL | Override |"), "markdown report should emit summary and DLL override tables")
    }

    private static func testPrefixRegistryTuner(tempRoot: URL) throws {
        let fm = FileManager.default
        let prefixDir = tempRoot.appendingPathComponent("reg_tune_prefix", isDirectory: true)
        try fm.createDirectory(at: prefixDir, withIntermediateDirectories: true)

        // Seed a UTF-8 BOM + CRLF user.reg with comments, timestamp, and multi-line hex continuation
        let seedReg = "WINE REGISTRY Version 2\r\n;; Preserve me\r\n\r\n[Control Panel\\\\Desktop] 1732700001\r\n\"Wallpaper\"=\"\"\r\n\"HexBlob\"=hex:01,02,\\\r\n  03,04\r\n"
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(Data(seedReg.utf8))
        let userRegURL = prefixDir.appendingPathComponent("user.reg")
        try bomData.write(to: userRegURL)

        // Invalid DPI rejected
        var caughtBadDPI = false
        do { _ = try PrefixRegistryTuner.setLogPixelsDPI(500, in: prefixDir) } catch PrefixRegistryTunerError.invalidValue { caughtBadDPI = true }
        try expectEqual(caughtBadDPI, true, "out-of-range DPI should throw invalidValue")

        // Apply DPI, Virtual Desktop, DLL override, and Audio Driver
        let dpiRes = try PrefixRegistryTuner.setLogPixelsDPI(192, in: prefixDir, prefixName: "TuneTest")
        try expectEqual(dpiRes.changed, true)
        try expectEqual(dpiRes.newValue, "dword:000000c0")
        let dpiRepeat = try PrefixRegistryTuner.setLogPixelsDPI(192, in: prefixDir, prefixName: "TuneTest")
        try expectEqual(dpiRepeat.changed, false, "repeat DPI write should be idempotent")

        let deskRes = try PrefixRegistryTuner.setVirtualDesktop(resolution: "1920x1080", in: prefixDir, prefixName: "TuneTest")
        try expectEqual(deskRes.count, 2)
        let dllRes = try PrefixRegistryTuner.setDllOverride(dll: "d3d12.dll", mode: "Native,Builtin", in: prefixDir, prefixName: "TuneTest")
        try expectEqual(dllRes.key, "d3d12", ".dll suffix should be stripped")
        try expectEqual(dllRes.newValue, "\"native,builtin\"")
        _ = try PrefixRegistryTuner.setAudioDriver("coreaudio", in: prefixDir, prefixName: "TuneTest")

        // Verify BOM, CRLF, comments & multi-line hex survived untouched, AND cross-verify with PrefixRegistryInspector!
        let finalRaw = try Data(contentsOf: userRegURL)
        try expect(finalRaw.starts(with: [0xEF, 0xBB, 0xBF]), "UTF-8 BOM must be preserved")
        let finalText = String(decoding: finalRaw.dropFirst(3), as: UTF8.self)
        try expect(finalText.contains("\r\n"), "CRLF line endings must be preserved")
        try expect(finalText.contains(";; Preserve me") && finalText.contains("03,04"), "comments and multi-line hex must survive")

        let inspected = try PrefixRegistryInspector.inspect(prefixURL: prefixDir, prefixName: "TuneTest")
        try expectEqual(inspected.logPixelsDPI, 192)
        try expectEqual(inspected.virtualDesktopName, "Default")
        try expectEqual(inspected.virtualDesktopResolution, "1920x1080")
        try expectEqual(inspected.audioDriver, "coreaudio")
        try expectEqual(inspected.dllOverrides["d3d12"], "native,builtin")

        // Delete DLL override & disable virtual desktop
        let delRes = try PrefixRegistryTuner.setDllOverride(dll: "d3d12", mode: nil, in: prefixDir, prefixName: "TuneTest")
        try expectEqual(delRes.changed, true)
        _ = try PrefixRegistryTuner.setVirtualDesktop(resolution: nil, in: prefixDir, prefixName: "TuneTest")
        let afterDelete = try PrefixRegistryInspector.inspect(prefixURL: prefixDir, prefixName: "TuneTest")
        try expectNil(afterDelete.dllOverrides["d3d12"])
        try expectNil(afterDelete.virtualDesktopName)
        try expect(PrefixRegistryTuner.formatText([dpiRes, delRes]).contains("TuneTest"), "formatText should include prefix name")
    }

    private static func testSaveBackupInspector(tempRoot: URL) throws {
        let fm = FileManager.default
        let prefixRoot = tempRoot.appendingPathComponent("save_inspect_prefixes", isDirectory: true)
        let backupsDir = tempRoot.appendingPathComponent("save_inspect_backups", isDirectory: true)
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)

        let pMgr = PrefixManager(prefixRoot: prefixRoot)
        let hadesSaveDir = pMgr.prefixURL(named: "Hades").appendingPathComponent("drive_c/users/steamuser/Documents/Saved Games/Hades", isDirectory: true)
        try fm.createDirectory(at: hadesSaveDir, withIntermediateDirectories: true)
        try Data("hades-save-payload-12345".utf8).write(to: hadesSaveDir.appendingPathComponent("Profile1.sav"))

        let goodArchive = backupsDir.appendingPathComponent("Hades-20261206.dmsaves.tar.gz")
        _ = try SaveBackupManager.exportSaves(prefixName: "Hades", to: goodArchive.path, prefixManager: pMgr)

        // Also drop a corrupted archive alongside the valid one
        let corruptArchive = backupsDir.appendingPathComponent("Corrupt.dmsaves.tar.gz")
        try Data("not-a-gzip-stream".utf8).write(to: corruptArchive)

        // listBackups discovers both without throwing, marks valid vs invalid, and supports prefixFilter
        let allEntries = SaveBackupInspector.listBackups(in: backupsDir)
        try expectEqual(allEntries.count, 2)
        let validEntries = allEntries.filter(\.manifestValid)
        let invalidEntries = allEntries.filter { !$0.manifestValid }
        try expectEqual(validEntries.count, 1)
        try expectEqual(invalidEntries.count, 1)
        try expectEqual(validEntries[0].prefixName, "Hades")
        try expectEqual(validEntries[0].fileCount, 1)

        let filtered = SaveBackupInspector.listBackups(in: backupsDir, prefixFilter: "hades")
        try expectEqual(filtered.count, 1)

        // Full SHA-256 verification passes on valid archive and fails gracefully on corrupt archive
        let okReport = SaveBackupInspector.verifyArchive(at: goodArchive, verifyChecksums: true)
        try expectEqual(okReport.isValid, true)
        try expectEqual(okReport.verifiedFileCount, 1)
        try expectEqual(okReport.checkedHashes, true)
        try expect(okReport.issues.isEmpty, "valid save archive should report zero issues")

        let badReport = SaveBackupInspector.verifyArchive(at: corruptArchive, verifyChecksums: true)
        try expectEqual(badReport.isValid, false)
        try expect(!badReport.issues.isEmpty, "corrupt save archive should report at least one issue")

        // Formatters redact home path
        let listText = SaveBackupInspector.formatListText(allEntries, home: tempRoot.path)
        try expect(listText.contains("Hades-20261206.dmsaves.tar.gz") && !listText.contains(tempRoot.path), "list text should redact home")
        let verifyText = SaveBackupInspector.formatVerificationText(okReport, home: tempRoot.path)
        try expect(verifyText.contains("VALID") && !verifyText.contains(tempRoot.path), "verify text should show VALID and redact home")
    }

    private static func testBenchmarkHistoryStore(tempRoot: URL) throws {
        let support = tempRoot.appendingPathComponent("bench_history_support", isDirectory: true)
        let store = BenchmarkHistoryStore(supportRoot: support)
        try expectEqual(store.load().count, 0, "fresh benchmark history should be empty")

        func makeCard(ts: String, gpu: String, build: String, uma: Double, cowMs: Double) -> BenchmarkScorecard {
            BenchmarkScorecard(
                schema: "directmetal.bench.v1",
                appVersion: "1.2.0",
                timestampUtc: ts,
                gpuName: gpu,
                gpuFamily: "Apple9",
                macosVersion: "26.7.1",
                macosBuild: build,
                workingSetGiB: 16.0,
                supportsMetal4: true,
                metrics: [
                    BenchmarkMetric(id: "metal_uma_bandwidth", label: "Metal UMA Compute Bandwidth", value: uma, unit: "GB/s", detail: "test"),
                    BenchmarkMetric(id: "apfs_cow_clone", label: "APFS CoW Clone Latency", value: cowMs, unit: "ms", detail: "test"),
                ]
            )
        }

        let m4Base = makeCard(ts: "2026-12-01T10:00:00Z", gpu: "Apple M4", build: "25G241", uma: 100.0, cowMs: 0.50)
        let m1Other = makeCard(ts: "2026-12-02T10:00:00Z", gpu: "Apple M1 Pro", build: "26B131", uma: 180.0, cowMs: 0.40)
        // Faster UMA (+15% improved) and SLOWER CoW latency (+20% regressed because lower latency is better!)
        let m4Latest = makeCard(ts: "2026-12-03T10:00:00Z", gpu: "Apple M4", build: "25G241", uma: 115.0, cowMs: 0.60)

        try store.append(m4Base)
        try store.append(m1Other)
        try store.append(m4Latest)

        let loaded = store.load()
        try expectEqual(loaded.count, 3)
        try expectEqual(loaded[0].timestampUtc, "2026-12-03T10:00:00Z", "newest run should be first")

        // compareLatest with preferSameHardware should skip M1 Pro and compare M4 latest vs M4 base
        guard let report = BenchmarkHistoryStore.compareLatest(in: loaded, preferSameHardware: true) else {
            throw TestFailure(message: "compareLatest returned nil for 3-entry history", file: #fileID, line: #line)
        }
        try expectEqual(report.sameHardwareAndOS, true)
        try expectEqual(report.baseline?.timestampUtc, "2026-12-01T10:00:00Z")
        try expectEqual(report.improvedCount, 1)
        try expectEqual(report.regressedCount, 1)
        try expectEqual(report.hasRegressions, true)

        let umaDelta = report.deltas.first(where: { $0.id == "metal_uma_bandwidth" })
        let cowDelta = report.deltas.first(where: { $0.id == "apfs_cow_clone" })
        try expectEqual(umaDelta?.trend, .improved, "higher GB/s should be improved")
        try expectEqual(cowDelta?.trend, .regressed, "higher ms latency should be regressed")

        let md = BenchmarkHistoryStore.formatMarkdown(report)
        try expect(md.contains("Metal UMA Compute Bandwidth") && md.contains("Regressed"), "markdown should emit comparison table")
        let txt = BenchmarkHistoryStore.formatText(report)
        try expect(txt.contains("IMPROVED") && txt.contains("REGRESSED"), "text should emit trend badges")

        try store.clear()
        try expectEqual(store.load().count, 0, "clear should empty history")
    }

    private static func testPrefixCloneManager(tempRoot: URL) throws {
        let fm = FileManager.default
        let root = tempRoot.appendingPathComponent("prefix_clone_root", isDirectory: true)
        let pMgr = PrefixManager(prefixRoot: root)
        let srcURL = pMgr.prefixURL(named: "SkyrimBase")
        try fm.createDirectory(at: srcURL.appendingPathComponent("drive_c", isDirectory: true), withIntermediateDirectories: true)
        try Data("original-mod-config".utf8).write(to: srcURL.appendingPathComponent("drive_c/mods.ini"))

        // Dry-run estimates files without creating destination
        let dry = try PrefixCloneManager.clonePrefix(from: "SkyrimBase", to: "SkyrimTest", dryRun: true, prefixManager: pMgr)
        try expectEqual(dry.dryRun, true)
        try expect(dry.fileCount >= 1, "dry-run should count files in source prefix")
        try expectEqual(fm.fileExists(atPath: pMgr.prefixURL(named: "SkyrimTest").path), false, "dry-run must not create destination")

        // Real APFS CoW clone
        let cloned = try PrefixCloneManager.clonePrefix(from: "SkyrimBase", to: "SkyrimTest", prefixManager: pMgr)
        try expectEqual(cloned.dryRun, false)
        try expectEqual(cloned.sourceName, "SkyrimBase")
        try expectEqual(cloned.destinationName, "SkyrimTest")
        let dstIni = pMgr.prefixURL(named: "SkyrimTest").appendingPathComponent("drive_c/mods.ini")
        try expectEqual(try String(contentsOf: dstIni, encoding: .utf8), "original-mod-config")

        // Mutating cloned file does not alter source (CoW isolation)
        try Data("mutated-in-clone".utf8).write(to: dstIni)
        try expectEqual(try String(contentsOf: srcURL.appendingPathComponent("drive_c/mods.ini"), encoding: .utf8), "original-mod-config")

        // Overwrite protection & default prefix guard
        var caughtExists = false
        do { _ = try PrefixCloneManager.clonePrefix(from: "SkyrimBase", to: "SkyrimTest", overwrite: false, prefixManager: pMgr) }
        catch PrefixCloneError.destinationAlreadyExists { caughtExists = true }
        try expectEqual(caughtExists, true, "existing destination without overwrite must throw")

        try fm.createDirectory(at: pMgr.prefixURL(named: "default"), withIntermediateDirectories: true)
        var caughtDefault = false
        do { _ = try PrefixCloneManager.clonePrefix(from: "SkyrimBase", to: "default", overwrite: true, prefixManager: pMgr) }
        catch PrefixCloneError.destinationAlreadyExists { caughtDefault = true }
        try expectEqual(caughtDefault, true, "overwriting existing 'default' prefix must be refused even with overwrite=true")

        let text = PrefixCloneManager.formatText(cloned, home: tempRoot.path)
        try expect(text.contains("SkyrimTest") && !text.contains(tempRoot.path), "formatText should redact home")
    }

    private static func testExecutableDriftDetector(tempRoot: URL) throws {
        let fm = FileManager.default
        let dir = tempRoot.appendingPathComponent("drift_detector_games", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        func writeSyntheticPE64(to url: URL, extraByte: UInt8) throws {
            var buf = Data(repeating: 0, count: 512)
            buf[0] = 0x4D; buf[1] = 0x5A
            buf[0x3C] = 0x40
            buf[0x40] = 0x50; buf[0x41] = 0x45
            buf[0x44] = 0x64; buf[0x45] = 0x86
            buf[0x54] = 0xF0
            buf[0x58] = 0x0B; buf[0x59] = 0x02
            buf[511] = extraByte
            try buf.write(to: url)
        }

        let stableExe = dir.appendingPathComponent("StableGame.exe")
        let patchedExe = dir.appendingPathComponent("PatchedGame.exe")
        let corruptExe = dir.appendingPathComponent("CorruptGame.exe")
        let missingExe = dir.appendingPathComponent("MissingGame.exe")

        try writeSyntheticPE64(to: stableExe, extraByte: 0x01)
        try writeSyntheticPE64(to: patchedExe, extraByte: 0x02)
        try Data("not-a-valid-pe".utf8).write(to: corruptExe)

        let stableProfile = try PEInspector.inspect(exePath: stableExe.path)
        let oldPatchedProfile = try PEInspector.inspect(exePath: patchedExe.path)

        // Now patch patchedExe on disk so its buildHash drifts!
        try writeSyntheticPE64(to: patchedExe, extraByte: 0xFF)

        var eStable = GameLibraryEntry(title: "Stable Game", exePath: stableExe.path, prefixName: "Stable")
        eStable.apply(profile: stableProfile)
        var ePatched = GameLibraryEntry(title: "Patched | Game", exePath: patchedExe.path, prefixName: "Patched")
        ePatched.apply(profile: oldPatchedProfile)
        ePatched.playCount = 7
        ePatched.isFavorite = true
        ePatched.fpsCap = 90
        let eCorrupt = GameLibraryEntry(title: "Corrupt Game", exePath: corruptExe.path, prefixName: "Corrupt")
        let eMissing = GameLibraryEntry(title: "Missing Game", exePath: missingExe.path, prefixName: "Missing")

        var lib = [eStable, ePatched, eCorrupt, eMissing]
        let report = ExecutableDriftDetector.audit(library: lib)
        try expectEqual(report.totalGames, 4)
        try expectEqual(report.unchangedCount, 1)
        try expectEqual(report.updatedCount, 1)
        try expectEqual(report.unreadableCount, 1)
        try expectEqual(report.missingCount, 1)
        try expectEqual(report.hasDrift, true)
        try expectEqual(report.items.first?.status, .missing, "missing items should sort first")

        // applyRefresh updates Patched Game's buildHash while keeping user settings & stats intact
        let refreshed = ExecutableDriftDetector.applyRefresh(to: &lib, report: report)
        try expectEqual(refreshed, 1)
        try expectEqual(lib[1].playCount, 7, "refresh must preserve playCount")
        try expectEqual(lib[1].isFavorite, true, "refresh must preserve isFavorite")
        try expectEqual(lib[1].fpsCap, 90, "refresh must preserve fpsCap")
        let afterReport = ExecutableDriftDetector.audit(library: [lib[0], lib[1]])
        try expectEqual(afterReport.hasDrift, false, "refreshed executable should now report unchanged")

        let text = ExecutableDriftDetector.formatText(report, home: tempRoot.path)
        try expect(!text.contains(tempRoot.path), "text report should redact home path")
        let md = ExecutableDriftDetector.formatMarkdown(report, home: tempRoot.path)
        try expect(md.contains("\\|") && !md.contains(tempRoot.path), "markdown report should escape pipes and redact home")
    }

    private static func testModLoaderDetector(tempRoot: URL) throws {
        let fm = FileManager.default
        let cleanDir = tempRoot.appendingPathComponent("clean_game", isDirectory: true)
        try fm.createDirectory(at: cleanDir, withIntermediateDirectories: true)
        let cleanReport = ModLoaderDetector.scan(gameDirectory: cleanDir)
        try expectEqual(cleanReport.isModded, false)
        try expectNil(cleanReport.mergedWineDllOverrides)

        // Standard Unreal Engine layout (<GameRoot>/Binaries/Win64/<Game>.exe) with BepInEx + UE4SS + ReShade
        let moddedRoot = tempRoot.appendingPathComponent("modded_ue_game", isDirectory: true)
        let win64Dir = moddedRoot.appendingPathComponent("Binaries/Win64", isDirectory: true)
        try fm.createDirectory(at: win64Dir, withIntermediateDirectories: true)
        try fm.createDirectory(at: moddedRoot.appendingPathComponent("BepInEx", isDirectory: true), withIntermediateDirectories: true)
        try Data().write(to: moddedRoot.appendingPathComponent("winhttp.dll"))
        try fm.createDirectory(at: win64Dir.appendingPathComponent("ue4ss", isDirectory: true), withIntermediateDirectories: true)
        try Data().write(to: win64Dir.appendingPathComponent("dwmapi.dll"))
        try Data().write(to: win64Dir.appendingPathComponent("dxgi.dll"))
        try Data("[GENERAL]\n".utf8).write(to: win64Dir.appendingPathComponent("ReShade.ini"))
        let exeURL = win64Dir.appendingPathComponent("MyUEGame-Win64-Shipping.exe")
        try Data().write(to: exeURL)

        let report = ModLoaderDetector.scan(exePath: exeURL.path)
        try expectEqual(report.isModded, true)
        try expectEqual(report.hasGraphicsProxyConflict, true)
        let kinds = Set(report.detectedLoaders.map(\.kind))
        try expect(kinds.contains(.bepInEx), "should detect BepInEx")
        try expect(kinds.contains(.ue4ss), "should detect UE4SS")
        try expect(kinds.contains(.graphicsProxy), "should detect ReShade/dxgi.dll conflict")
        try expectEqual(report.mergedWineDllOverrides, "dwmapi=n,b;winhttp=n,b", "merged overrides should be sorted deterministically")

        let text = ModLoaderDetector.formatText(report, home: tempRoot.path)
        try expect(text.contains("dwmapi=n,b;winhttp=n,b") && !text.contains(tempRoot.path), "text report should include merged overrides and redact home")
        let md = ModLoaderDetector.formatMarkdown(report, home: tempRoot.path)
        try expect(md.contains("BepInEx") && !md.contains(tempRoot.path), "markdown report should include loader details and redact home")
    }

    private static func testLibraryEmptyStateAndCompactMetadata() throws {
        // Active filter detection must account for collections, quick filters and (trimmed) search text.
        try expect(!LibraryEmptyState.hasActiveFilters(query: "  ", filter: .all, collectionID: nil),
                   "whitespace-only search with no filter or collection is not filtering")
        try expect(LibraryEmptyState.hasActiveFilters(query: "", filter: .all, collectionID: "col-1"),
                   "an active collection alone counts as an active filter")
        try expect(LibraryEmptyState.hasActiveFilters(query: "", filter: .dx12, collectionID: nil),
                   "a quick filter counts as an active filter")
        try expect(LibraryEmptyState.hasActiveFilters(query: "hades", filter: .all, collectionID: nil),
                   "search text counts as an active filter")

        try expectEqual(LibraryEmptyState.message(query: "", filter: .all, collectionName: "Couch Co-op"),
                        "No games in collection “Couch Co-op”")
        try expectEqual(LibraryEmptyState.message(query: "", filter: .dx9, collectionName: "Couch Co-op"),
                        "No DX9 games in “Couch Co-op”")
        try expectEqual(LibraryEmptyState.message(query: " zelda ", filter: .dx12, collectionName: "Couch Co-op"),
                        "No matches for “zelda” in DX12 in “Couch Co-op”")
        try expectEqual(LibraryEmptyState.message(query: "", filter: .dx11, collectionName: nil),
                        "No DX11 games in your library")
        try expectEqual(LibraryEmptyState.message(query: "", filter: .all, collectionName: nil),
                        "No games in your library")

        // Compact metadata and the primary API tag drive the sidebar rows and gallery cards.
        let entry = GameLibraryEntry(title: "Metadata Probe", exePath: "/tmp/probe.exe", prefixName: "default",
                                     architecture: "x86_64", detectedAPIs: ["D3D11", "D3D12"],
                                     totalPlaySeconds: 5400, storeSource: "steam")
        try expectEqual(LauncherStyle.primaryAPI(for: entry), "DX12", "highest Direct3D level should lead")
        try expectEqual(LauncherStyle.compactMetadata(for: entry), "Steam · x86_64 · 1.5 hrs")
        try expectEqual(LauncherStyle.compactMetadata(for: entry, includeAPI: true), "DX12 · Steam · x86_64 · 1.5 hrs")
        let bare = GameLibraryEntry(title: "Bare", exePath: "/tmp/bare.exe", prefixName: "default")
        try expectNil(LauncherStyle.primaryAPI(for: bare))
        try expectEqual(LauncherStyle.compactMetadata(for: bare), "", "unknown arch, no store and no playtime yields no metadata")
        try expectEqual(GameDetailTab.allCases.map(\.rawValue),
                        ["Play & Graphics", "Environment & Mods", "Diagnostics & Storage"])
    }

    private static func testStorefrontConnectionManager(tempRoot: URL) throws {
        // 1. All official vendor installer URLs must pass HTTPS + allowlist; arbitrary/HTTP URLs must be rejected.
        for kind in StorefrontKind.allCases {
            try expect(StorefrontConnectionManager.isAllowedInstallerURL(kind.installerURL),
                       "\(kind.displayName) installer URL must be allowlisted HTTPS")
        }
        try expect(!StorefrontConnectionManager.isAllowedInstallerURL(URL(string: "http://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe")!),
                   "non-HTTPS installer URL must be rejected")
        try expect(!StorefrontConnectionManager.isAllowedInstallerURL(URL(string: "https://evil.example.com/SteamSetup.exe")!),
                   "untrusted host installer URL must be rejected")

        // 2. Prefix & Heroic detection inside an isolated temp HOME.
        let fm = FileManager.default
        let fakeHome = tempRoot.appendingPathComponent("storefront_home", isDirectory: true)
        let steamExe = fakeHome.appendingPathComponent(
            "Library/Application Support/DirectMetal/Prefixes/steam/drive_c/Program Files (x86)/Steam/steam.exe")
        let heroicEpic = fakeHome.appendingPathComponent(
            "Library/Application Support/heroic/legendaryConfig/legendary/installed.json")
        try fm.createDirectory(at: steamExe.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: heroicEpic.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: steamExe)
        try Data("{}".utf8).write(to: heroicEpic)

        let prevHome = ProcessInfo.processInfo.environment["HOME"]
        setenv("HOME", fakeHome.path, 1)
        defer {
            if let prevHome { setenv("HOME", prevHome, 1) } else { unsetenv("HOME") }
        }

        let sampleLib = [
            GameLibraryEntry(title: "Hades", exePath: "/tmp/Hades.exe", prefixName: "steam", storeSource: "steam"),
            GameLibraryEntry(title: "Alan Wake 2", exePath: "/tmp/AW2.exe", prefixName: "epic", storeSource: "epic"),
        ]
        let statuses = StorefrontConnectionManager.detectAll(library: sampleLib)
        try expectEqual(statuses[.steam]?.installSource, .directMetalPrefix("steam"))
        try expectEqual(statuses[.steam]?.canOpenClient, true)
        try expectEqual(statuses[.steam]?.gameCount, 1)
        try expectEqual(statuses[.epic]?.installSource, .heroicLinked)
        try expectEqual(statuses[.epic]?.isConnected, true)
        try expectEqual(statuses[.gog]?.installSource, .notConnected)

        // 3. Consumer quality preset inference.
        var perfEntry = sampleLib[0]
        perfEntry.perfProfile = .ultra
        perfEntry.upscaleMode = "performance"
        try expectEqual(SimpleQualityPreset.infer(from: perfEntry), .performance)
        perfEntry.perfProfile = .balanced
        perfEntry.upscaleMode = "quality"
        try expectEqual(SimpleQualityPreset.infer(from: perfEntry), .balanced)
        perfEntry.upscaleMode = "off"
        try expectEqual(SimpleQualityPreset.infer(from: perfEntry), .auto)
    }

    private static func testUXPolishLiveSyncAndSteamLibraryFolders(tempRoot: URL) throws {
        let fm = FileManager.default

        // 1. libraryfolders.vdf parsing: nested (modern) + legacy layouts, escaped backslashes, de-duplicated.
        let modernVDF = #"""
        "libraryfolders"
        {
            "0"
            {
                "path"		"C:\\Program Files (x86)\\Steam"
                "label"		""
                "apps"
                {
                    "228980"		"123456"
                }
            }
            "1"
            {
                "path"		"D:\\SteamLibrary"
            }
            "2"
            {
                "path"		"C:\\Games\\SteamLib"
            }
            "3"
            {
                "path"		"C:\\..\\..\\etc"
            }
            "4"
            {
                "path"		"E:\\Missing"
            }
            "5"
            {
                "path"		"D:\\SteamLibrary"
            }
        }
        """#
        try expectEqual(GameLibraryManager.parseLibraryFolderPaths(modernVDF),
                        [#"C:\Program Files (x86)\Steam"#, #"D:\SteamLibrary"#, #"C:\Games\SteamLib"#,
                         #"C:\..\..\etc"#, #"E:\Missing"#])
        let legacyVDF = #"""
        "LibraryFolders"
        {
            "TimeNextStatsReport"		"1700000000"
            "ContentStatsID"		"-123"
            "1"		"F:\\Steam Games"
        }
        """#
        try expectEqual(GameLibraryManager.parseLibraryFolderPaths(legacyVDF), [#"F:\Steam Games"#])

        // 2. steamappsDirectories: main library + D: (dosdevices symlink) + C:\Games; traversal & unknown drives rejected.
        let prefixesDir = tempRoot.appendingPathComponent("vdf_prefixes", isDirectory: true)
        let supportDir = tempRoot.appendingPathComponent("vdf_support", isDirectory: true)
        let prefix = prefixesDir.appendingPathComponent("steam", isDirectory: true)
        let driveC = prefix.appendingPathComponent("drive_c", isDirectory: true)
        let mainSteamapps = driveC.appendingPathComponent("Program Files (x86)/Steam/steamapps", isDirectory: true)
        let externalDrive = tempRoot.appendingPathComponent("vdf_external_drive", isDirectory: true)
        let dLibrary = externalDrive.appendingPathComponent("SteamLibrary/steamapps", isDirectory: true)
        let cLibrary = driveC.appendingPathComponent("Games/SteamLib/steamapps", isDirectory: true)
        for dir in [mainSteamapps, dLibrary, cLibrary, prefix.appendingPathComponent("dosdevices", isDirectory: true)] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try fm.createSymbolicLink(atPath: prefix.appendingPathComponent("dosdevices/d:").path,
                                  withDestinationPath: externalDrive.path)
        try Data(modernVDF.utf8).write(to: mainSteamapps.appendingPathComponent("libraryfolders.vdf"))

        func key(_ u: URL) -> String { u.resolvingSymlinksInPath().standardizedFileURL.path }
        let dirs = GameLibraryManager.steamappsDirectories(inPrefix: prefix).map(key)
        try expectEqual(dirs, [mainSteamapps, dLibrary, cLibrary].map(key),
                        "main + secondary Steam libraries, de-duplicated, traversal and unmapped drives rejected")
        try expectNil(GameLibraryManager.steamLibraryRoot(#"C:\..\..\etc"#, prefix: prefix), "'..' traversal rejected")
        try expectNil(GameLibraryManager.steamLibraryRoot(#"E:\Missing"#, prefix: prefix), "unmapped drive rejected")

        // 3. A game installed into the secondary D: library is auto-discovered by the scan.
        let gameDir = dLibrary.appendingPathComponent("common/Secondary Quest", isDirectory: true)
        try fm.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try makeSyntheticPE(is64Bit: true, importedDLLs: ["d3d11.dll"])
            .write(to: gameDir.appendingPathComponent("SecondaryQuest.exe"))
        try Data(#"""
        "AppState"
        {
            "appid"		"999001"
            "name"		"Secondary Quest"
            "installdir"		"Secondary Quest"
        }
        """#.utf8).write(to: dLibrary.appendingPathComponent("appmanifest_999001.acf"))
        let mgr = GameLibraryManager(supportRoot: supportDir, prefixRoot: prefixesDir)
        let found = try expectNotNil(mgr.scanSteamLibraries().first(where: { $0.title == "Secondary Quest" }),
                                     "game in a libraryfolders.vdf secondary library must be discovered")
        try expectEqual(found.storeSource, "steam")
        try expectEqual(found.prefixName, "steam")
        let fp1 = mgr.storeManifestFingerprint()
        try expect(fp1.contains("SteamLibrary/steamapps"), "manifest fingerprint should cover secondary libraries")

        // 4. Concentric radii.
        try expectEqual(DMRadius.concentric(outer: 18, inset: 6), 12)
        try expectEqual(DMRadius.concentric(outer: 10, inset: 14), 0, "never negative")
        try expectEqual(DMRadius.concentric(outer: 14, inset: -3), 14, "negative inset treated as zero")

        // 5. Toast state: newer toast replaces older; stale auto-dismiss timers never dismiss the replacement.
        var center = DMToastCenter()
        let first = center.present("Added to Favorites", systemImage: "star.fill", tone: .accent)
        try expectEqual(center.current, first)
        let second = center.present("Dock shortcut created", systemImage: "app", tone: .success)
        try expect(!center.dismiss(id: first.id), "stale timer must not dismiss the newer toast")
        try expectEqual(center.current?.message, "Dock shortcut created")
        try expect(center.dismiss(id: second.id), "the visible toast dismisses")
        try expectNil(center.current)
        try expectEqual(DMToastCenter.autoDismissSeconds, 2.8)

        // 6. Quiet-sync throttle: at most once per 8 s.
        var throttle = QuietSyncThrottle()
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
        try expect(throttle.shouldRun(now: t0), "first quiet sync runs")
        try expect(!throttle.shouldRun(now: t0.addingTimeInterval(3)), "re-activation within 8 s is throttled")
        try expect(throttle.shouldRun(now: t0.addingTimeInterval(8.5)), "quiet sync runs again after 8 s")

        // 7. Three-way merge: user edits win, removals stick, new games are reported.
        let a = GameLibraryEntry(title: "Hades", exePath: "/tmp/ux/Hades.exe", prefixName: "steam", storeSource: "steam")
        let b = GameLibraryEntry(title: "Celeste", exePath: "/tmp/ux/Celeste.exe", prefixName: "steam", storeSource: "steam")
        let c = GameLibraryEntry(title: "Inscryption", exePath: "/tmp/ux/Inscryption.exe", prefixName: "steam",
                                 storeSource: "steam")
        let d = GameLibraryEntry(title: "Disco", exePath: "/tmp/ux/Disco.exe", prefixName: "gog", storeSource: "gog")
        var aEdited = a
        aEdited.isFavorite = true
        var bRefreshed = b
        bRefreshed.storeGameID = "504230"
        let outcome = LibrarySyncMerge.merge(snapshot: [a, b, c], current: [aEdited, b],
                                             scanned: [a, bRefreshed, c, d])
        try expectEqual(outcome.merged.map(\.title), ["Hades", "Celeste", "Disco"])
        try expectEqual(outcome.merged[0].isFavorite, true, "edit made during the scan must win")
        try expectEqual(outcome.merged[1].storeGameID, "504230", "scan metadata applies to untouched entries")
        try expectEqual(outcome.added.map(\.title), ["Disco"], "Inscryption was removed mid-scan and stays removed")

        try expectEqual(LibrarySyncMerge.toastMessage(added: [c]), "Added Inscryption from Steam")
        try expectEqual(LibrarySyncMerge.toastMessage(added: [b, c]), "Added 2 new games from Steam")
        try expectEqual(LibrarySyncMerge.toastMessage(added: [c, d]), "Added 2 new games")

        // 8. Recovery card trigger + specular rim palette.
        try expect(LaunchRecovery.isFailure(exitCode: 1, failure: nil), "non-zero exit is a failure")
        try expect(LaunchRecovery.isFailure(exitCode: nil, failure: "wineserver missing"), "thrown launch is a failure")
        try expect(!LaunchRecovery.isFailure(exitCode: 0, failure: nil), "clean exit is not a failure")
        try expect(!LaunchRecovery.isFailure(exitCode: nil, failure: nil), "unknown outcome is not a failure")
        try expectEqual(DMSpecular.colors(dark: true).count, 2)
        try expectEqual(DMSpecular.colors(dark: false).count, 2)
    }

    private static func testRemoteArtworkFetcherAndDiskCache(tempRoot: URL) throws {
        let fm = FileManager.default
        let cacheDir = tempRoot.appendingPathComponent("artwork_remote_cache", isDirectory: true)
        let prefixDir = tempRoot.appendingPathComponent("artwork_remote_prefixes", isDirectory: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: prefixDir, withIntermediateDirectories: true)

        // 1. HTTPS allowlist enforcement (strictly Steam CDN & store hosts, no HTTP or spoofed hosts).
        let validURL = try expectNotNil(URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/1145360/header.jpg"))
        try expect(RemoteArtworkFetcher.isAllowedURL(validURL), "official fastly Steam CDN HTTPS URL allowed")
        try expect(!RemoteArtworkFetcher.isAllowedURL(URL(string: "http://shared.fastly.steamstatic.com/header.jpg")!),
                   "plain HTTP rejected")
        try expect(!RemoteArtworkFetcher.isAllowedURL(URL(string: "https://evil-steamstatic.com/header.jpg")!),
                   "spoofed host rejected")
        try expect(!RemoteArtworkFetcher.isAllowedURL(URL(string: "https://example.com/header.jpg")!),
                   "arbitrary host rejected")

        // 2. Candidate URLs reject malformed / path-traversal AppIDs.
        let candidates = RemoteArtworkFetcher.bannerCandidateURLs(for: "1145360")
        try expect(candidates.count >= 3, "expected multiple Steam CDN fallback URLs")
        try expect(candidates.allSatisfy(RemoteArtworkFetcher.isAllowedURL), "all candidate URLs must be allowlisted")
        try expectEqual(RemoteArtworkFetcher.bannerCandidateURLs(for: "../etc").count, 0)
        try expectEqual(RemoteArtworkFetcher.bannerCandidateURLs(for: "notanid").count, 0)

        // 3. Pure Steam storesearch JSON parser prefers exact match over DLC and rejects unrelated titles.
        let searchJSON = #"""
        {
            "total": 3,
            "items": [
                {"type": "app", "name": "REANIMAL: The Prisoner", "id": 4733900},
                {"type": "app", "name": "REANIMAL", "id": 2129530},
                {"type": "app", "name": "Completely Different Game", "id": 999999}
            ]
        }
        """#
        try expectEqual(RemoteArtworkFetcher.bestStoreSearchAppID(from: Data(searchJSON.utf8), forTitle: "REANIMAL"), "2129530")
        try expectNil(RemoteArtworkFetcher.bestStoreSearchAppID(from: Data(searchJSON.utf8), forTitle: "Unrelated Title XYZ"))

        // 4. Profile-based AppID resolution works offline even when entry.steamAppID is nil.
        let mgr = GameArtworkManager(prefixRoot: prefixDir, artworkCacheDir: cacheDir)
        let hades = GameLibraryEntry(title: "Hades", exePath: "/tmp/no-steam/Hades.exe", prefixName: "hades")
        let reanimal = GameLibraryEntry(title: "REANIMAL", exePath: "/tmp/no-steam/REANIMAL.exe", prefixName: "reanimal")
        let nfs = GameLibraryEntry(title: "Need For Speed - Hot Pursuit", exePath: "/tmp/no-steam/NFS11.exe", prefixName: "nfs")
        try expectEqual(mgr.resolvedSteamAppID(for: hades), "1145360")
        try expectEqual(mgr.resolvedSteamAppID(for: reanimal), "2129530")
        try expectEqual(mgr.resolvedSteamAppID(for: nfs), "47870")

        // 5. Persisted title->AppID lookup works for custom titles not in GameProfileRegistry.
        let custom = GameLibraryEntry(title: "Custom Indie Adventure", exePath: "/tmp/no-steam/Indie.exe", prefixName: "indie")
        try expectNil(mgr.resolvedSteamAppID(for: custom))
        RemoteArtworkFetcher.saveCachedAppID("777888", forTitle: custom.title, in: cacheDir)
        RemoteArtworkFetcher.invalidateAppIDMapCache()
        try expectEqual(mgr.resolvedSteamAppID(for: custom), "777888")

        // 6. Disk-cached wide banner JPEG resolves synchronously offline with provenance "steam-cache";
        //    tiny or square images are rejected by decodeWideBanner and cachedRemoteBanner.
        func makeJPEG(width: Int, height: Int) throws -> Data {
            let rep = try expectNotNil(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = ctx
                NSColor.systemBlue.setFill()
                NSRect(x: 0, y: 0, width: width, height: height).fill()
                ctx.flushGraphics()
            }
            NSGraphicsContext.restoreGraphicsState()
            return try expectNotNil(rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]))
        }

        let wideJPEG = try makeJPEG(width: 460, height: 215)
        let squareJPEG = try makeJPEG(width: 256, height: 256)
        try expectNotNil(RemoteArtworkFetcher.decodeWideBanner(wideJPEG), "460x215 JPEG is valid wide banner")
        try expectNil(RemoteArtworkFetcher.decodeWideBanner(squareJPEG), "256x256 square JPEG rejected as wide banner")

        let hadesCacheURL = try expectNotNil(RemoteArtworkFetcher.bannerCacheURL(appID: "1145360", in: cacheDir))
        try wideJPEG.write(to: hadesCacheURL)
        let resolved = try expectNotNil(mgr.resolveArtwork(for: hades, style: .banner),
                                        "disk-cached Steam cover must resolve synchronously")
        try expectEqual(resolved.source, "steam-cache")
        try expectEqual(resolved.pixelWidth, 460)
        try expectEqual(resolved.pixelHeight, 215)
        try expect(GameArtworkManager.isWideArtwork(resolved.image), "cached banner must classify as wide artwork")

        // 7. Primary action state & toast action labels for installed vs uninstalled Steam vs missing exe.
        let liveExe = tempRoot.appendingPathComponent("real_game.exe")
        try Data([0x4D, 0x5A]).write(to: liveExe)
        let installedEntry = GameLibraryEntry(title: "Installed", exePath: liveExe.path, prefixName: "default")
        var uninstalledSteam = GameLibraryEntry(title: "Apex Legends", exePath: "", prefixName: "steam", storeSource: "steam")
        uninstalledSteam.steamAppID = "1172470"
        let missingStandalone = GameLibraryEntry(title: "Missing", exePath: "/nonexistent/missing.exe", prefixName: "default")
        try expect(installedEntry.isExecutableInstalled, "existing exe is installed")
        try expectEqual(installedEntry.primaryActionTitle, "Play")
        try expect(!uninstalledSteam.isExecutableInstalled, "empty exePath is not installed")
        try expect(uninstalledSteam.canInstallViaSteam, "uninstalled Steam catalog entry can install via Steam")
        try expectEqual(uninstalledSteam.primaryActionTitle, "Install")
        try expect(!missingStandalone.isExecutableInstalled, "nonexistent exe is not installed")
        try expect(!missingStandalone.canInstallViaSteam, "non-Steam entry cannot install via Steam")
        try expectEqual(missingStandalone.primaryActionTitle, "Locate")

        var tc = DMToastCenter()
        let actionToast = tc.present("Apex Legends exited", systemImage: "exclamationmark.triangle.fill",
                                     tone: .warning, actionLabel: "Details")
        try expectEqual(actionToast.actionLabel, "Details")
        try expect(tc.dismiss(id: actionToast.id), "actionable toast dismisses cleanly by id")

        // 8. Wedged-Steam recovery detection & `ps etime` parser.
        try expectEqual(StorefrontRecovery.parseElapsedSeconds("00:15"), 15)
        try expectEqual(StorefrontRecovery.parseElapsedSeconds("08:38:01"), 8 * 3600 + 38 * 60 + 1)
        try expectEqual(StorefrontRecovery.parseElapsedSeconds("2-01:02:03"), 2 * 86_400 + 3600 + 120 + 3)
        try expectNil(StorefrontRecovery.parseElapsedSeconds("invalid"))
        try expect(!StorefrontRecovery.isSteamWedged(steamUptimeSeconds: 5, hasWebHelper: false),
                   "freshly booting Steam is not wedged yet")
        try expect(!StorefrontRecovery.isSteamWedged(steamUptimeSeconds: 300, hasWebHelper: true),
                   "Steam with active steamwebhelper is healthy")
        try expect(StorefrontRecovery.isSteamWedged(steamUptimeSeconds: 300, hasWebHelper: false),
                   "long-running Steam with zero steamwebhelper is wedged")
    }
}
