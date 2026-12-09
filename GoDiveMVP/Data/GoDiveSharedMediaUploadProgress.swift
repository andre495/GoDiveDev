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
        box.lock.unlock()
        post()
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

        func percent(of fraction: Double?) -> Int? {
            guard let fraction else { return nil }
            return Int((min(max(fraction, 0), 1) * 100).rounded())
        }
    }

    nonisolated private static let box = Box()
}
