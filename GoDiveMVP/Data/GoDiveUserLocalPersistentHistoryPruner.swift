import Foundation
import os
import SQLite3
import SwiftData

/// **`GoDiveUserLocal`** has CloudKit off, but SwiftData still records persistent history for every
/// profile-sample save. Processing that history holds the store SQL queue across suspend, and iOS
/// kills the app with **`0x8BADF00D`** (“Failed to terminate gracefully after 5.0s”).
///
/// Profile rows stay. Only the history tables are removed. The CloudKit user store is left alone.
enum GoDiveUserLocalPersistentHistoryPruner: Sendable {

    private nonisolated static let log = Logger(subsystem: "PrimoSoftware.GoDiveMVP", category: "UserLocalHistory")

    /// Core Data persistent-history tables inside a SwiftData SQLite store.
    private nonisolated static let historyTableNames = ["ACHANGE", "ATRANSACTION", "ATRANSACTIONSTRING"]

    private nonisolated static let scheduleState = OSAllocatedUnfairLock(initialState: ScheduleState())
    private nonisolated static let observerToken = OSAllocatedUnfairLock<NSObjectProtocol?>(initialState: nil)

    private struct ScheduleState: Sendable {
        var scheduled = false
        var running = false
        /// Ignores the save notification **`deleteHistory`** itself can post.
        var cooldownUntil: Date = .distantPast
    }

    /// Deletes history rows before **`ModelContainer`** opens the file, so the first history scan is empty.
    /// Failures are logged and ignored — store open must still proceed.
    @discardableResult
    nonisolated static func purgeOnDiskHistoryIfPresent(storeURL: URL) -> Int {
        purgeSQLiteHistory(at: storeURL, truncateWAL: true)
    }

    /// Drops history in the open **`GoDiveUserLocal`** file only. The CloudKit user store is a different file.
    nonisolated static func purgeOpenStoreHistory(container: ModelContainer) {
        guard let configuration = container.configurations.first(where: {
            $0.name == AppSwiftDataDualStoreFactory.userLocalStoreName
        }), !configuration.isStoredInMemoryOnly else {
            return
        }
        _ = purgeSQLiteHistory(at: configuration.url, truncateWAL: false)
    }

    /// After later saves, prune again while the app is still foregrounded so the next suspend is cheap.
    nonisolated static func startForegroundPurgeObserver(container: ModelContainer) {
        let token = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: nil
        ) { _ in
            schedulePurge(container: container)
        }
        let previous = observerToken.withLock { current in
            let old = current
            current = token
            return old
        }
        if let previous {
            NotificationCenter.default.removeObserver(previous)
        }
    }

    private nonisolated static func purgeSQLiteHistory(at storeURL: URL, truncateWAL: Bool) -> Int {
        let path = storeURL.path
        guard FileManager.default.fileExists(atPath: path) else { return 0 }

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
            log.error("User-local history purge skipped: store could not be opened")
            if let db {
                sqlite3_close(db)
            }
            return 0
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1_500)

        var deleted = 0
        for table in historyTableNames {
            guard sqliteTableExists(table, in: db) else { continue }
            let sql = "DELETE FROM \"\(table)\";"
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                log.error("User-local history purge failed for one history table")
                continue
            }
            deleted += Int(sqlite3_changes(db))
        }
        if truncateWAL {
            sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
        }
        if deleted > 0 {
            log.info("Purged \(deleted, privacy: .public) user-local history rows")
        }
        return deleted
    }

    private nonisolated static func schedulePurge(container: ModelContainer) {
        let shouldStart = scheduleState.withLock { state -> Bool in
            if state.running || state.scheduled || Date() < state.cooldownUntil {
                return false
            }
            state.scheduled = true
            return true
        }
        guard shouldStart else { return }
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(800))
            scheduleState.withLock { state in
                state.scheduled = false
                state.running = true
            }
            purgeOpenStoreHistory(container: container)
            scheduleState.withLock { state in
                state.running = false
                state.cooldownUntil = Date().addingTimeInterval(2)
            }
        }
    }

    private nonisolated static func sqliteTableExists(_ name: String, in db: OpaquePointer) -> Bool {
        let sql = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return false
        }
        defer { sqlite3_finalize(statement) }
        return name.withCString { cString in
            guard sqlite3_bind_text(statement, 1, cString, -1, nil) == SQLITE_OK else { return false }
            return sqlite3_step(statement) == SQLITE_ROW
        }
    }
}
