import FirebaseAuth
import FirebaseStorage
import Foundation
import os
import SwiftData

/// What to do with one staged Garmin FIT file after decode or save.
enum GarminInboxFileDisposition: Equatable, Sendable {
    /// Save it as a snorkel instead of a dive.
    case trySnorkel
    /// Imported, already in the log, or not a dive/snorkel. Delete the staged file.
    case remove
    /// Download or decode failed in a way that may succeed later.
    case keep
}

enum GarminInboxImportPolicy {
    static let maxDownloadBytes: Int64 = 8 * 1024 * 1024

    nonisolated static func isInboxObjectName(_ name: String) -> Bool {
        guard name.hasSuffix(".fit"), name.count > 4 else { return false }
        let stem = name.dropLast(4)
        guard stem.count >= 4, stem.count <= 80 else { return false }
        return stem.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 48...57, 65...90, 97...122, 45, 95:
                return true
            default:
                return false
            }
        }
    }

    static func route(diveDecode error: FitDecodeError) -> GarminInboxFileDisposition {
        switch error {
        case .wrongActivityKindForDiveImport:
            return .trySnorkel
        case .readFailed:
            return .keep
        case .emptyFile, .notAFitFile, .noDivingSession, .unsupportedDiveSubSport,
             .missingStartTime, .multipleDivingSessionsInOneFile, .multipleDistinctTankSensorsAmbiguous:
            return .remove
        }
    }

    static func route(snorkelDecode error: FitSnorkelDecodeError) -> GarminInboxFileDisposition {
        switch error {
        case .readFailed:
            return .keep
        case .emptyFile, .notAFitFile, .noSnorkelSession, .wrongActivityKindForSnorkelImport,
             .missingStartTime, .multipleSnorkelSessionsInOneFile:
            return .remove
        }
    }

    static func shouldRemoveStagedFile(dive outcome: DiveFileImportOutcome) -> Bool {
        if outcome.primaryInsertedDiveId != nil { return true }
        if (outcome.skippedDuplicateCount ?? 0) > 0 { return true }
        return outcome.userMessage.hasPrefix("This dive is already in your log")
    }

    static func shouldRemoveStagedFile(snorkel outcome: SnorkelFileImportOutcome) -> Bool {
        if outcome.primaryInsertedActivityId != nil { return true }
        return outcome.userMessage.hasPrefix("This snorkel session looks like one already in your log")
    }
}

/// Pulls FIT files Garmin staged for this Firebase user and imports them with the existing decoders.
@MainActor
enum GarminInboxImportSync {
    private static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "GarminInbox")
    private static var isImporting = false

    static func importStagedFiles(modelContext: ModelContext) async {
        guard !isImporting else { return }
        guard UserDefaults.standard.bool(forKey: AppUserSettings.garminConnectedKey) else { return }
        GoDiveFirebaseBootstrap.configureIfNeeded()
        guard GoDiveFirebaseBootstrap.isConfigured else { return }
        guard let uid = Auth.auth().currentUser?.uid,
              uid.count >= 8,
              uid.allSatisfy({ $0.isLetter || $0.isNumber })
        else {
            return
        }
        guard AccountSession.shared.currentProfile != nil else { return }

        isImporting = true
        defer { isImporting = false }

        let folder = Storage.storage().reference().child("users/\(uid)/garminInbox")
        let listed: StorageListResult
        do {
            listed = try await folder.listAll()
        } catch {
            log.error("Garmin inbox list failed")
            return
        }

        let attachMedia = UserDefaults.standard.bool(forKey: AppUserSettings.autoUploadMediaToActivitiesKey)
        let files = listed.items.filter { GarminInboxImportPolicy.isInboxObjectName($0.name) }
        if !files.isEmpty {
            GarminImportBannerCenter.shared.noteImportStarted(fileCount: files.count)
        }
        var removed = 0
        var kept = 0
        var inserted: [GarminImportedActivity] = []
        for item in files {
            await Task.yield()
            let data: Data
            do {
                data = try await item.data(maxSize: GarminInboxImportPolicy.maxDownloadBytes)
            } catch {
                kept += 1
                continue
            }
            let outcome = await importFile(data, modelContext: modelContext, attachMedia: attachMedia)
            if let activity = outcome.inserted {
                inserted.append(activity)
            }
            switch outcome.disposition {
            case .remove:
                do {
                    try await item.delete()
                    removed += 1
                } catch {
                    log.error("Garmin inbox delete failed")
                    kept += 1
                }
            case .keep, .trySnorkel:
                kept += 1
            }
        }
        if !files.isEmpty {
            GarminImportBannerCenter.shared.noteImportFinished(inserted: inserted)
        }
        if removed > 0 || kept > 0 {
            log.info("Garmin inbox import removed=\(removed, privacy: .public) kept=\(kept, privacy: .public)")
        }
    }

    private struct FileOutcome {
        var disposition: GarminInboxFileDisposition
        var inserted: GarminImportedActivity?
    }

    private static func importFile(
        _ data: Data,
        modelContext: ModelContext,
        attachMedia: Bool
    ) async -> FileOutcome {
        do {
            let activity = try FitDiveFileDecoder.buildDiveActivity(from: data)
            let outcome = await FitDiveFileImport.persistImportedActivity(
                activity,
                modelContext: modelContext,
                attachMedia: attachMedia,
                createMissingDiveSites: true
            )
            let disposition: GarminInboxFileDisposition = GarminInboxImportPolicy.shouldRemoveStagedFile(dive: outcome)
                ? .remove
                : .keep
            let inserted = outcome.primaryInsertedDiveId.map {
                GarminImportedActivity(id: $0, kind: .dive)
            }
            return FileOutcome(disposition: disposition, inserted: inserted)
        } catch let error as FitDecodeError {
            switch GarminInboxImportPolicy.route(diveDecode: error) {
            case .trySnorkel:
                return await importSnorkel(data, modelContext: modelContext, attachMedia: attachMedia)
            case .remove:
                return FileOutcome(disposition: .remove, inserted: nil)
            case .keep:
                return FileOutcome(disposition: .keep, inserted: nil)
            }
        } catch {
            return FileOutcome(disposition: .keep, inserted: nil)
        }
    }

    private static func importSnorkel(
        _ data: Data,
        modelContext: ModelContext,
        attachMedia: Bool
    ) async -> FileOutcome {
        do {
            let activity = try FitSnorkelFileDecoder.buildSnorkelActivity(from: data)
            let outcome = await FitSnorkelFileImport.persistImportedActivity(
                activity,
                modelContext: modelContext,
                attachMedia: attachMedia,
                createMissingDiveSites: true
            )
            let disposition: GarminInboxFileDisposition = GarminInboxImportPolicy.shouldRemoveStagedFile(snorkel: outcome)
                ? .remove
                : .keep
            let inserted = outcome.primaryInsertedActivityId.map {
                GarminImportedActivity(id: $0, kind: .snorkel)
            }
            return FileOutcome(disposition: disposition, inserted: inserted)
        } catch let error as FitSnorkelDecodeError {
            return FileOutcome(
                disposition: GarminInboxImportPolicy.route(snorkelDecode: error),
                inserted: nil
            )
        } catch {
            return FileOutcome(disposition: .keep, inserted: nil)
        }
    }
}
