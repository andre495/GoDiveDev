import Foundation

/// Byte totals for one shared-media file in an activity upload.
nonisolated enum GoDiveSharedMediaUploadProgress: Sendable {
    struct Slot: Equatable, Sendable {
        var totalBytes: Int64
        var uploadedBytes: Int64
    }

    /// Uploaded bytes divided by the bytes of every file registered so far. `nil` when nothing is sized yet.
    nonisolated static func fraction(of slots: [Slot]) -> Double? {
        let total = slots.reduce(Int64(0)) { $0 + max(0, $1.totalBytes) }
        guard total > 0 else { return nil }
        let uploaded = slots.reduce(Int64(0)) { partial, slot in
            partial + min(max(0, slot.uploadedBytes), max(0, slot.totalBytes))
        }
        return min(1, Double(uploaded) / Double(total))
    }

    /// Fraction of the file currently sending. Finished files are omitted so the bar cannot treat them as the active slice.
    nonisolated static func inProgressFileFraction(of slots: [Slot]) -> Double? {
        var best: Double?
        for slot in slots {
            guard slot.totalBytes > 0, slot.uploadedBytes < slot.totalBytes else { continue }
            let fraction = Double(min(max(0, slot.uploadedBytes), slot.totalBytes)) / Double(slot.totalBytes)
            if let best, fraction <= best { continue }
            best = fraction
        }
        return best
    }
}

/// How many shared media items have a finished content upload, out of the items in this publish.
nonisolated enum GoDiveSharedMediaUploadItemProgress: Sendable {
    struct Counts: Equatable, Sendable {
        var completed: Int
        var total: Int
    }

    /// `completed` is items whose full photo or video URL is saved. `total` is at least the
    /// thumbnailed rows, and at least `plannedTotal` when the publish already knows the set.
    nonisolated static func counts(
        items: [GoDiveSharedMediaPublishState.PublishedMediaRecord],
        plannedTotal: Int = 0
    ) -> Counts {
        var recorded = 0
        var completed = 0
        for item in items {
            let thumb = item.thumbnailURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !thumb.isEmpty else { continue }
            recorded += 1
            let content = (item.contentURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !content.isEmpty {
                completed += 1
            }
        }
        let total = max(plannedTotal, recorded)
        return Counts(completed: min(completed, total), total: total)
    }
}

/// In-memory byte progress for the activity currently publishing shared media.
nonisolated enum GoDiveSharedMediaUploadProgressStore: Sendable {
    nonisolated static let didChangeNotification = Notification.Name(
        "goDiveSharedMediaUploadProgressDidChange"
    )

    nonisolated static func fileKey(mediaID: UUID, tier: GoDiveSharedMediaStorage.Tier) -> String {
        "\(mediaID.uuidString).\(tier.rawValue)"
    }

    nonisolated static func reset(activityID: UUID) {
        box.lock.lock()
        box.slotsByActivity[activityID] = [:]
        box.lastPercent[activityID] = nil
        box.itemCountsByActivity[activityID] = nil
        box.lock.unlock()
        post()
    }

    nonisolated static func setItemCounts(
        activityID: UUID,
        counts: GoDiveSharedMediaUploadItemProgress.Counts
    ) {
        let total = max(0, counts.total)
        let completed = min(max(0, counts.completed), total)
        let normalized = GoDiveSharedMediaUploadItemProgress.Counts(completed: completed, total: total)
        box.lock.lock()
        let changed = box.itemCountsByActivity[activityID] != normalized
        box.itemCountsByActivity[activityID] = normalized
        box.lock.unlock()
        if changed { post() }
    }

    nonisolated static func itemCounts(for activityID: UUID) -> GoDiveSharedMediaUploadItemProgress.Counts? {
        box.lock.lock()
        defer { box.lock.unlock() }
        return box.itemCountsByActivity[activityID]
    }

    nonisolated static func beginFile(activityID: UUID, key: String, totalBytes: Int64) {
        let total = max(0, totalBytes)
        box.lock.lock()
        var slots = box.slotsByActivity[activityID] ?? [:]
        slots[key] = GoDiveSharedMediaUploadProgress.Slot(totalBytes: total, uploadedBytes: 0)
        box.slotsByActivity[activityID] = slots
        let shouldPost = notePercentChangeLocked(activityID: activityID)
        box.lock.unlock()
        if shouldPost { post() }
    }

    nonisolated static func updateFile(activityID: UUID, key: String, uploadedBytes: Int64) {
        box.lock.lock()
        guard var slots = box.slotsByActivity[activityID], var slot = slots[key] else {
            box.lock.unlock()
            return
        }
        let uploaded = min(max(0, uploadedBytes), max(0, slot.totalBytes))
        guard uploaded != slot.uploadedBytes else {
            box.lock.unlock()
            return
        }
        slot.uploadedBytes = uploaded
        slots[key] = slot
        box.slotsByActivity[activityID] = slots
        let shouldPost = notePercentChangeLocked(activityID: activityID)
        box.lock.unlock()
        if shouldPost { post() }
    }

    nonisolated static func finishFile(activityID: UUID, key: String) {
        box.lock.lock()
        guard var slots = box.slotsByActivity[activityID], var slot = slots[key] else {
            box.lock.unlock()
            return
        }
        slot.uploadedBytes = max(0, slot.totalBytes)
        slots[key] = slot
        box.slotsByActivity[activityID] = slots
        let shouldPost = notePercentChangeLocked(activityID: activityID)
        box.lock.unlock()
        if shouldPost { post() }
    }

    nonisolated static func inProgressFileFraction(for activityID: UUID) -> Double? {
        box.lock.lock()
        let slots = Array((box.slotsByActivity[activityID] ?? [:]).values)
        box.lock.unlock()
        return GoDiveSharedMediaUploadProgress.inProgressFileFraction(of: slots)
    }

    nonisolated static func fraction(for activityID: UUID) -> Double? {
        box.lock.lock()
        let slots = Array((box.slotsByActivity[activityID] ?? [:]).values)
        box.lock.unlock()
        return GoDiveSharedMediaUploadProgress.fraction(of: slots)
    }

    /// Posts only when the displayed percent changes, so Storage callbacks do not redraw every packet.
    nonisolated private static func notePercentChangeLocked(activityID: UUID) -> Bool {
        let slots = Array((box.slotsByActivity[activityID] ?? [:]).values)
        let percent = box.percent(of: GoDiveSharedMediaUploadProgress.fraction(of: slots))
        guard percent != box.lastPercent[activityID] else { return false }
        box.lastPercent[activityID] = percent
        return true
    }

    nonisolated private static func post() {
        let name = didChangeNotification
        if Thread.isMainThread {
            NotificationCenter.default.post(name: name, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: name, object: nil)
            }
        }
    }

    nonisolated private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var slotsByActivity: [UUID: [String: GoDiveSharedMediaUploadProgress.Slot]] = [:]
        var lastPercent: [UUID: Int] = [:]
        var itemCountsByActivity: [UUID: GoDiveSharedMediaUploadItemProgress.Counts] = [:]

        func percent(of fraction: Double?) -> Int? {
            guard let fraction else { return nil }
            return Int((min(max(fraction, 0), 1) * 100).rounded())
        }
    }

    nonisolated private static let box = Box()
}
