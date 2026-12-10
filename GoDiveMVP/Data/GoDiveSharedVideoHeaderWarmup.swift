import AVFoundation
import Foundation

/// Loads the MP4 header for friend-shared video so **`AVPlayer`** can start from an already-open asset.
///
/// Only **`isPlayable`** and **`duration`** are loaded (the fast-start header). The file is not downloaded
/// and nothing is written to **`GoDiveSharedMediaCache`**.
@MainActor
final class GoDiveSharedVideoHeaderWarmup {
    static let shared = GoDiveSharedVideoHeaderWarmup()

    private var assets: [String: AVURLAsset] = [:]
    private var order: [String] = []
    private var loadedKeys: Set<String> = []
    private var loadingKeys: Set<String> = []
    private let capacity: Int
    private let loadHeader: @MainActor (AVURLAsset) async -> Bool

    init(
        capacity: Int = 6,
        loadHeader: @escaping @MainActor (AVURLAsset) async -> Bool = { asset in
            do {
                _ = try await asset.load(.isPlayable, .duration)
                return true
            } catch {
                return false
            }
        }
    ) {
        self.capacity = max(1, capacity)
        self.loadHeader = loadHeader
    }

    /// Firebase Storage video URLs, de-duplicated, in input order. Photos and other hosts are dropped.
    nonisolated static func urlsToWarm(_ raw: [String]) -> [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        urls.reserveCapacity(raw.count)
        for item in raw {
            guard GoDiveSharedMediaCache.isVideoFile(item),
                  let url = GoDiveRemoteURLPolicy.sanitizedFirebaseStorageURL(from: item)
            else { continue }
            let key = url.absoluteString
            guard seen.insert(key).inserted else { continue }
            urls.append(url)
        }
        return urls
    }

    /// Starts header loads for policy-safe video URLs. Returns after the assets are retained; loads finish in the background.
    func warm(remoteURLStrings: [String]) {
        for url in Self.urlsToWarm(remoteURLStrings) {
            scheduleLoad(for: url, asset: assetForWarmup(url))
        }
    }

    /// Player item that reuses a warmed remote asset. Local files play directly.
    func playerItem(for url: URL) -> AVPlayerItem {
        if url.isFileURL {
            return AVPlayerItem(url: url)
        }
        guard let sanitized = GoDiveRemoteURLPolicy.sanitizedFirebaseStorageURL(from: url.absoluteString) else {
            return AVPlayerItem(url: url)
        }
        let asset = assetForWarmup(sanitized)
        scheduleLoad(for: sanitized, asset: asset)
        return AVPlayerItem(asset: asset)
    }

    func retainsAsset(for url: URL) -> Bool {
        assets[url.absoluteString] != nil
    }

    private func scheduleLoad(for url: URL, asset: AVURLAsset) {
        let key = url.absoluteString
        guard !loadedKeys.contains(key), !loadingKeys.contains(key) else { return }
        loadingKeys.insert(key)
        Task { @MainActor in
            let loaded = await self.loadHeader(asset)
            self.loadingKeys.remove(key)
            if loaded, self.assets[key] === asset {
                self.loadedKeys.insert(key)
            }
        }
    }

    private func assetForWarmup(_ url: URL) -> AVURLAsset {
        let key = url.absoluteString
        if let existing = assets[key] {
            touch(key)
            return existing
        }
        let asset = AVURLAsset(url: url)
        assets[key] = asset
        order.append(key)
        evictIfNeeded()
        return asset
    }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    private func evictIfNeeded() {
        while order.count > capacity {
            let oldest = order.removeFirst()
            assets[oldest] = nil
            loadedKeys.remove(oldest)
            loadingKeys.remove(oldest)
        }
    }
}
