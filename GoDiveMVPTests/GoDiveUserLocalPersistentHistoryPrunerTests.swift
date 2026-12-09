//
//  GoDiveUserLocalPersistentHistoryPrunerTests.swift
//  GoDiveMVPTests
//

import Foundation
import SQLite3
import SwiftData
import Testing
@testable import GoDiveMVP

struct GoDiveUserLocalPersistentHistoryPrunerTests {

    @Test func purgeOnDiskHistoryDeletesHistoryTablesAndLeavesModelRows() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("user-local-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("GoDiveUserLocal.store")
        try seedHistoryFixture(at: storeURL)

        let deleted = GoDiveUserLocalPersistentHistoryPruner.purgeOnDiskHistoryIfPresent(storeURL: storeURL)
        #expect(deleted == 4)
        #expect(rowCount(in: storeURL, table: "ACHANGE") == 0)
        #expect(rowCount(in: storeURL, table: "ATRANSACTION") == 0)
        #expect(rowCount(in: storeURL, table: "ATRANSACTIONSTRING") == 0)
        #expect(rowCount(in: storeURL, table: "KEEPME") == 1)
    }

    @Test func purgeOnDiskHistoryMissingStoreIsNoOp() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString).store")
        #expect(GoDiveUserLocalPersistentHistoryPruner.purgeOnDiskHistoryIfPresent(storeURL: missing) == 0)
    }

    @Test func purgeOpenStoreHistoryKeepsProfilePointsAndUserStoreHistory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("user-local-history-open-\(UUID().uuidString)", isDirectory: true)
        let suite = "GoDiveUserLocalHistory.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        let opened = try AppSwiftDataDualStoreBootstrap.openProductionContainer(
            defaults: defaults,
            rootDirectory: root,
            enableUserCloudKitSync: false
        )
        let container = opened.container
        let context = ModelContext(container)
        let dive = DiveActivity(
            source: .manual,
            startTime: Date(),
            durationMinutes: 20,
            maxDepthMeters: 12
        )
        context.insert(dive)
        context.insert(
            DiveProfilePoint(timestamp: Date(), depthMeters: 8, dive: dive)
        )
        try context.save()

        #expect(try context.fetchCount(FetchDescriptor<DiveProfilePoint>()) == 1)

        let localURL = try #require(storeURL(named: AppSwiftDataDualStoreFactory.userLocalStoreName, in: container))
        let userURL = try #require(storeURL(named: AppSwiftDataDualStoreFactory.userStoreName, in: container))
        #expect(rowCount(in: localURL, table: "ATRANSACTION") > 0)
        insertMarkerRow(in: userURL)

        GoDiveUserLocalPersistentHistoryPruner.purgeOpenStoreHistory(container: container)

        #expect(try context.fetchCount(FetchDescriptor<DiveProfilePoint>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<DiveActivity>()) == 1)
        #expect(rowCount(in: localURL, table: "ATRANSACTION") == 0)
        #expect(rowCount(in: localURL, table: "ACHANGE") == 0)
        #expect(rowCount(in: userURL, table: "KEEPME") == 1)
    }

    private func storeURL(named name: String, in container: ModelContainer) -> URL? {
        container.configurations.first { $0.name == name }?.url
    }

    private func insertMarkerRow(in url: URL) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else { return }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1_500)
        sqlite3_exec(
            db,
            "CREATE TABLE IF NOT EXISTS KEEPME (Z_PK INTEGER PRIMARY KEY, ZNAME TEXT); INSERT INTO KEEPME (ZNAME) VALUES ('user-store');",
            nil,
            nil,
            nil
        )
    }

    private func seedHistoryFixture(at url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
            throw SeedError.openFailed
        }
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE ACHANGE (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER);
        CREATE TABLE ATRANSACTION (Z_PK INTEGER PRIMARY KEY, ZTIMESTAMP INTEGER);
        CREATE TABLE ATRANSACTIONSTRING (Z_PK INTEGER PRIMARY KEY, Z_STRING TEXT);
        CREATE TABLE KEEPME (Z_PK INTEGER PRIMARY KEY, ZNAME TEXT);
        INSERT INTO ACHANGE (Z_ENT) VALUES (1), (2);
        INSERT INTO ATRANSACTION (ZTIMESTAMP) VALUES (1);
        INSERT INTO ATRANSACTIONSTRING (Z_STRING) VALUES ('x');
        INSERT INTO KEEPME (ZNAME) VALUES ('profile-point');
        """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw SeedError.seedFailed
        }
    }

    private func rowCount(in url: URL, table: String) -> Int {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return -1
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \"\(table)\";", -1, &statement, nil) == SQLITE_OK,
              let statement
        else { return -1 }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return -1 }
        return Int(sqlite3_column_int(statement, 0))
    }

    private enum SeedError: Error {
        case openFailed
        case seedFailed
    }
}
