import Foundation
import SwiftData
import UniformTypeIdentifiers

/// What a shared `.fit` file should do. Snorkel is only the fallback when the dive decoder recognizes that sport.
enum SharedFitFileRoute: Equatable, Sendable {
    case trySnorkel
    /// A FIT activity that is not a scuba dive or a snorkel.
    case neither
    /// Show the decoder message and do not try the other pipeline.
    case reject
}

enum SharedFitFileKind: Equatable, Sendable {
    case dive
    case snorkel
    case unsupported(message: String)
}

/// Opens a `.fit` file from the iOS share sheet and imports it with the existing dive or snorkel decoder.
enum SharedFitFileImport {
    static let neitherMessage = "This FIT file isn't a scuba dive or a snorkel, so it wasn't imported."
    static let signInMessage = "Sign in to import this activity."

    nonisolated static func isIncomingFitFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if url.pathExtension.lowercased() == "fit" { return true }
        let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
        return type?.identifier == "com.garmin.fit"
    }

    nonisolated static func route(diveDecode error: FitDecodeError) -> SharedFitFileRoute {
        switch error {
        case .wrongActivityKindForDiveImport:
            return .trySnorkel
        case .noDivingSession:
            return .neither
        case .emptyFile, .notAFitFile, .readFailed, .unsupportedDiveSubSport, .missingStartTime,
             .multipleDivingSessionsInOneFile, .multipleDistinctTankSensorsAmbiguous:
            return .reject
        }
    }

    nonisolated static func route(snorkelDecode error: FitSnorkelDecodeError) -> SharedFitFileRoute {
        switch error {
        case .noSnorkelSession, .wrongActivityKindForSnorkelImport:
            return .neither
        case .emptyFile, .notAFitFile, .readFailed, .missingStartTime, .multipleSnorkelSessionsInOneFile:
            return .reject
        }
    }

    static func kind(for data: Data) -> SharedFitFileKind {
        do {
            _ = try FitDiveFileDecoder.buildDiveActivity(from: data)
            return .dive
        } catch let error as FitDecodeError {
            switch route(diveDecode: error) {
            case .trySnorkel:
                return snorkelKind(for: data)
            case .neither:
                return .unsupported(message: neitherMessage)
            case .reject:
                return .unsupported(message: GoDiveUserFacingError.importUserMessage(for: error))
            }
        } catch {
            return .unsupported(message: GoDiveUserFacingError.importUserMessage(for: error))
        }
    }

    @MainActor
    static func importFile(
        at url: URL,
        modelContext: ModelContext,
        owner: UserProfile? = nil,
        attachMedia: Bool = true
    ) async -> SharedFitFileImportResult {
        let data: Data
        do {
            data = try readFile(at: url)
        } catch {
            GoDiveUserFacingError.recordImportRejection(error)
            return SharedFitFileImportResult(
                userMessage: GoDiveUserFacingError.importUserMessage(for: error),
                inserted: nil
            )
        }

        switch kind(for: data) {
        case .dive:
            let outcome = await FitDiveFileImport.importFitData(
                data,
                modelContext: modelContext,
                owner: owner,
                attachMedia: attachMedia
            )
            let inserted = outcome.primaryInsertedDiveId.map {
                GarminImportedActivity(id: $0, kind: .dive)
            }
            return SharedFitFileImportResult(userMessage: outcome.userMessage, inserted: inserted)
        case .snorkel:
            let outcome = await FitSnorkelFileImport.importFitData(
                data,
                modelContext: modelContext,
                owner: owner,
                attachMedia: attachMedia
            )
            let inserted = outcome.primaryInsertedActivityId.map {
                GarminImportedActivity(id: $0, kind: .snorkel)
            }
            return SharedFitFileImportResult(userMessage: outcome.userMessage, inserted: inserted)
        case .unsupported(let message):
            return SharedFitFileImportResult(userMessage: message, inserted: nil)
        }
    }

    private static func snorkelKind(for data: Data) -> SharedFitFileKind {
        do {
            _ = try FitSnorkelFileDecoder.buildSnorkelActivity(from: data)
            return .snorkel
        } catch let error as FitSnorkelDecodeError {
            switch route(snorkelDecode: error) {
            case .neither, .trySnorkel:
                return .unsupported(message: neitherMessage)
            case .reject:
                return .unsupported(message: GoDiveUserFacingError.importUserMessage(for: error))
            }
        } catch {
            return .unsupported(message: GoDiveUserFacingError.importUserMessage(for: error))
        }
    }

    /// Security-scoped when the system provides a scope. Inbox copies from the share sheet are readable without one.
    private nonisolated static func readFile(at url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data = try DiveFileImportLimits.readCappedFileData(from: url, kind: .fit)
        removeCopiedInboxFile(url)
        return data
    }

    private nonisolated static func removeCopiedInboxFile(_ url: URL) {
        guard url.isFileURL else { return }
        guard url.standardizedFileURL.path.contains("/Documents/Inbox/") else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

struct SharedFitFileImportResult: Equatable, Sendable {
    var userMessage: String
    var inserted: GarminImportedActivity?
}
