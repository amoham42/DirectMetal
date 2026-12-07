import AppKit
import Foundation

// MARK: - Remote Steam Cover Art Fetcher & Disk Cache

/// Fetches official wide Steam cover art (`capsule_616x353.jpg`, `header.jpg`, `library_hero.jpg`)
/// over HTTPS from allowlisted Steam CDN hosts and caches validated JPEGs on disk under
/// `~/Library/Caches/DirectMetal/Artwork/` so subsequent launches load synchronously offline.
enum RemoteArtworkFetcher {
    static let allowedHosts: Set<String> = [
        "shared.fastly.steamstatic.com",
        "shared.akamai.steamstatic.com",
        "cdn.akamai.steamstatic.com",
        "cdn.cloudflare.steamstatic.com",
        "store.steampowered.com",
    ]

    private static let appIDMapFileName = "resolved_appids.json"
    private static let appIDMapLock = NSLock()
    private static var appIDMapCache: [String: [String: String]] = [:]

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = [
            "User-Agent": "DirectMetal/\(RuntimeLauncher.appVersion()) (macOS)",
            "Accept": "image/jpeg, image/png, application/json",
        ]
        return URLSession(configuration: config, delegate: SteamRedirectGuard.shared, delegateQueue: nil)
    }()

    static func isOfflineMode() -> Bool {
        ProcessInfo.processInfo.environment["DIRECTMETAL_OFFLINE"] == "1"
    }

    static func isAllowedURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased()
        else { return false }
        return allowedHosts.contains(host)
    }

    static func defaultCacheDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        return base.appendingPathComponent("DirectMetal/Artwork", isDirectory: true)
    }

    static func bannerCacheURL(appID: String, in cacheDir: URL) -> URL? {
        guard SteamLibraryLocator.isAppID(appID) else { return nil }
        return cacheDir.appendingPathComponent("\(appID)_banner.jpg")
    }

    /// Ordered Steam CDN cover URLs: `capsule_616x353.jpg` (near-16:9) first, then universal `header.jpg`
    /// mirrors, then `library_hero.jpg`.
    static func bannerCandidateURLs(for appID: String) -> [URL] {
        guard SteamLibraryLocator.isAppID(appID) else { return [] }
        let raw = [
            "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(appID)/capsule_616x353.jpg",
            "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(appID)/header.jpg",
            "https://cdn.akamai.steamstatic.com/steam/apps/\(appID)/header.jpg",
            "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(appID)/library_hero.jpg",
        ]
        return raw.compactMap { URL(string: $0) }.filter(isAllowedURL)
    }

    static func storeSearchURL(for title: String) -> URL? {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2 else { return nil }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "store.steampowered.com"
        comps.path = "/api/storesearch/"
        comps.queryItems = [
            URLQueryItem(name: "term", value: cleaned),
            URLQueryItem(name: "l", value: "english"),
            URLQueryItem(name: "cc", value: "US"),
        ]
        guard let url = comps.url, isAllowedURL(url) else { return nil }
        return url
    }

    /// Validates and decodes downloaded wide banner data (`>= 200x100`, landscape aspect > 1.15).
    static func decodeWideBanner(_ data: Data) -> NSImage? {
        guard data.count >= 512, data.count < 16 << 20,
              let rep = NSBitmapImageRep(data: data),
              rep.pixelsWide >= 200, rep.pixelsHigh >= 100,
              Double(rep.pixelsWide) > Double(rep.pixelsHigh) * 1.15,
              let cg = rep.cgImage
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
    }

    // MARK: - Pure Store Search Parser

    private struct StoreSearchResponse: Decodable {
        struct Item: Decodable {
            let id: Int
            let name: String
            let type: String?
        }
        let items: [Item]?
    }

    /// Selects the closest Steam AppID from Steam's `/api/storesearch/` JSON payload without accepting
    /// unrelated titles.
    static func bestStoreSearchAppID(from data: Data, forTitle title: String) -> String? {
        guard let decoded = try? JSONDecoder().decode(StoreSearchResponse.self, from: data),
              let items = decoded.items, !items.isEmpty
        else { return nil }

        let targetNorm = GameProfileRegistry.normalizedTitle(title)
        guard !targetNorm.isEmpty else { return nil }
        let apps = items.filter { ($0.type ?? "app").lowercased() == "app" && SteamLibraryLocator.isAppID(String($0.id)) }
        guard !apps.isEmpty else { return nil }

        // 1. Exact normalized title match.
        if let exact = apps.first(where: { GameProfileRegistry.normalizedTitle($0.name) == targetNorm }) {
            return String(exact.id)
        }

        // 2. Clean prefix match (e.g. "Hades" vs "Hades (2020)" or "Need for Speed Hot Pursuit" vs Remastered).
        if let prefixed = apps.first(where: {
            let candidate = GameProfileRegistry.normalizedTitle($0.name)
            return !candidate.isEmpty && (candidate.hasPrefix(targetNorm) || targetNorm.hasPrefix(candidate))
        }) {
            return String(prefixed.id)
        }

        // 3. Significant token overlap (>= 60% of target words match).
        let targetTokens = significantTokens(title)
        guard !targetTokens.isEmpty else { return nil }
        var bestID: String?
        var bestScore = 0.0
        for item in apps {
            let itemTokens = significantTokens(item.name)
            guard !itemTokens.isEmpty else { continue }
            let shared = targetTokens.intersection(itemTokens).count
            let coverage = Double(shared) / Double(targetTokens.count)
            if coverage >= 0.6 && coverage > bestScore {
                bestScore = coverage
                bestID = String(item.id)
            }
        }
        return bestID
    }

    private static func significantTokens(_ text: String) -> Set<String> {
        let stop: Set<String> = ["the", "of", "and", "in", "to", "a", "an", "for", "on", "at"]
        let parts = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let filtered = parts.filter { $0.count >= 2 && !stop.contains($0) }
        return Set(filtered.isEmpty ? parts : filtered)
    }

    // MARK: - Title -> AppID Disk Cache

    static func cachedAppID(forTitle title: String, in cacheDir: URL) -> String? {
        let key = GameProfileRegistry.normalizedTitle(title)
        guard !key.isEmpty else { return nil }
        let map = loadAppIDMap(in: cacheDir)
        guard let id = map[key], SteamLibraryLocator.isAppID(id) else { return nil }
        return id
    }

    static func saveCachedAppID(_ appID: String, forTitle title: String, in cacheDir: URL) {
        let key = GameProfileRegistry.normalizedTitle(title)
        guard !key.isEmpty, SteamLibraryLocator.isAppID(appID) else { return }
        let dirKey = cacheDir.standardizedFileURL.path
        var map = loadAppIDMap(in: cacheDir)
        if map[key] == appID { return }
        map[key] = appID
        appIDMapLock.lock()
        appIDMapCache[dirKey] = map
        appIDMapLock.unlock()

        let fm = FileManager.default
        try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let fileURL = cacheDir.appendingPathComponent(appIDMapFileName)
        if let encoded = try? JSONSerialization.data(withJSONObject: map, options: [.sortedKeys]) {
            try? encoded.write(to: fileURL, options: .atomic)
        }
    }

    static func invalidateAppIDMapCache() {
        appIDMapLock.lock()
        appIDMapCache.removeAll()
        appIDMapLock.unlock()
    }

    private static func loadAppIDMap(in cacheDir: URL) -> [String: String] {
        let dirKey = cacheDir.standardizedFileURL.path
        appIDMapLock.lock()
        if let hit = appIDMapCache[dirKey] {
            appIDMapLock.unlock()
            return hit
        }
        appIDMapLock.unlock()

        let fileURL = cacheDir.appendingPathComponent(appIDMapFileName)
        let loaded: [String: String]
        if let data = try? Data(contentsOf: fileURL),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            loaded = dict
        } else {
            loaded = [:]
        }
        appIDMapLock.lock()
        appIDMapCache[dirKey] = loaded
        appIDMapLock.unlock()
        return loaded
    }

    // MARK: - Async Network Fetch (Deduplicated)

    static func searchSteamAppID(forTitle title: String, cacheDir: URL) async -> String? {
        guard !isOfflineMode() else { return nil }
        if let cached = cachedAppID(forTitle: title, in: cacheDir) { return cached }
        guard let url = storeSearchURL(for: title) else { return nil }
        let norm = GameProfileRegistry.normalizedTitle(title)
        guard !norm.isEmpty else { return nil }
        return await RemoteArtworkCoordinator.shared.resolveSearch(key: "\(cacheDir.path)|\(norm)") {
            guard let (data, resp) = try? await session.data(from: url),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let appID = bestStoreSearchAppID(from: data, forTitle: title)
            else { return nil }
            saveCachedAppID(appID, forTitle: title, in: cacheDir)
            return appID
        }
    }

    static func downloadBanner(appID: String, cacheDir: URL) async -> NSImage? {
        guard !isOfflineMode(),
              let destination = bannerCacheURL(appID: appID, in: cacheDir)
        else { return nil }
        if let existing = GameArtworkManager.decodeImage(at: destination),
           GameArtworkManager.isWideArtwork(existing) {
            return existing
        }
        let key = "\(cacheDir.path)|\(appID)"
        return await RemoteArtworkCoordinator.shared.resolveDownload(key: key) {
            for url in bannerCandidateURLs(for: appID) {
                guard let (data, resp) = try? await session.data(from: url),
                      let http = resp as? HTTPURLResponse, http.statusCode == 200,
                      let img = decodeWideBanner(data)
                else { continue }
                try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                try? data.write(to: destination, options: .atomic)
                return img
            }
            return nil
        }
    }
}

// MARK: - Redirect Host Guard & Request Coalescing

private final class SteamRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = SteamRedirectGuard()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url, RemoteArtworkFetcher.isAllowedURL(url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}

private struct SendableImageBox: @unchecked Sendable {
    let image: NSImage?
}

private actor RemoteArtworkCoordinator {
    static let shared = RemoteArtworkCoordinator()

    private var inFlightDownloads: [String: Task<SendableImageBox, Never>] = [:]
    private var failedDownloads: Set<String> = []
    private var inFlightSearches: [String: Task<String?, Never>] = [:]
    private var failedSearches: Set<String> = []

    func resolveDownload(key: String, work: @escaping @Sendable () async -> NSImage?) async -> NSImage? {
        if failedDownloads.contains(key) { return nil }
        if let existing = inFlightDownloads[key] {
            return await existing.value.image
        }
        let task = Task<SendableImageBox, Never> { SendableImageBox(image: await work()) }
        inFlightDownloads[key] = task
        let box = await task.value
        inFlightDownloads[key] = nil
        if box.image == nil { failedDownloads.insert(key) }
        return box.image
    }

    func resolveSearch(key: String, work: @escaping @Sendable () async -> String?) async -> String? {
        if failedSearches.contains(key) { return nil }
        if let existing = inFlightSearches[key] {
            return await existing.value
        }
        let task = Task<String?, Never> { await work() }
        inFlightSearches[key] = task
        let result = await task.value
        inFlightSearches[key] = nil
        if result == nil { failedSearches.insert(key) }
        return result
    }

    func reset() {
        failedDownloads.removeAll()
        failedSearches.removeAll()
    }
}

extension RemoteArtworkFetcher {
    static func resetSessionMisses() {
        Task { await RemoteArtworkCoordinator.shared.reset() }
    }
}
