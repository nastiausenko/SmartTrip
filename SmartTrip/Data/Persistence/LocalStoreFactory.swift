import CryptoKit
import Foundation
import SQLite3
import SwiftData

enum LocalDataScope: Equatable {
    case guest
    case account(projectID: String, uid: String)

    var directory: String {
        switch self {
        case .guest: return "guest"
        case let .account(projectID, uid):
            let identity = "\(projectID.utf8.count):\(projectID)\(uid)"
            let hash = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            return "accounts/\(hash)"
        }
    }
}

@MainActor
final class LocalStoreFactory {
    private let root: URL
    private let legacyURL: URL
    private let files = FileManager.default

    init(root: URL, legacyURL: URL) {
        self.root = root
        self.legacyURL = legacyURL
    }

    static func live() throws -> LocalStoreFactory {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true,
        )
        return LocalStoreFactory(
            root: support.appending(path: "LocalStores"),
            legacyURL: ModelConfiguration().url,
        )
    }

    func storeURL(for scope: LocalDataScope) -> URL {
        root.appending(path: scope.directory).appending(path: "default.store")
    }

    func open(_ scope: LocalDataScope) throws -> ModelContainer {
        // Always settle legacy ownership before opening any account store.
        try prepareGuest()
        let url = storeURL(for: scope)
        try createDirectory(url.deletingLastPathComponent())
        return try TripPersistence.makeContainer(url: url)
    }

    private func createDirectory(_ url: URL) throws {
        try files.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        )
    }

    private func prepareGuest() throws {
        let guest = storeURL(for: .guest).deletingLastPathComponent()
        let marker = guest.appending(path: "migration-complete")
        if files.fileExists(atPath: marker.path) {
            return
        }
        guard !files.fileExists(atPath: guest.path) else {
            throw StoreError.uncommittedGuest
        }
        try createDirectory(root)
        let staging = root.appending(path: "guest-staging")
        if files.fileExists(atPath: staging.path) {
            try files.removeItem(at: staging)
        }
        try createDirectory(staging)
        defer { try? files.removeItem(at: staging) }
        if files.fileExists(atPath: legacyURL.path) {
            let backup = root.appending(path: "legacy-backup")
            if !files.fileExists(atPath: backup.path) {
                let pending = root.appending(path: "backup-staging")
                if files.fileExists(atPath: pending.path) {
                    try files.removeItem(at: pending)
                }
                try createDirectory(pending)
                try snapshot(to: pending)
                try files.moveItem(at: pending, to: backup)
            }
            for entry in try files.contentsOfDirectory(at: backup, includingPropertiesForKeys: nil) {
                try files.copyItem(at: entry, to: staging.appending(path: entry.lastPathComponent))
            }
            try autoreleasepool {
                let container = try TripPersistence.makeContainer(url: staging.appending(path: "default.store"))
                _ = try SwiftDataTripRepository(container: container).fetchTrips()
            }
            try Self.checkDatabase(staging.appending(path: "default.store"))
        }
        // Publishing the directory and its marker is one same-volume rename.
        try Data().write(to: staging.appending(path: "migration-complete"), options: .atomic)
        try files.moveItem(at: staging, to: guest)
    }

    private func snapshot(to directory: URL) throws {
        // SQLite backup includes committed WAL pages, even if no checkpoint has occurred.
        let target = directory.appending(path: "default.store")
        try Self.withDatabase(legacyURL, flags: SQLITE_OPEN_READONLY) { source in
            try Self.withDatabase(target, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) { destination in
                guard let backup = sqlite3_backup_init(destination, "main", source, "main")
                else {
                    throw StoreError.database(
                        "backup init",
                        sqlite3_errcode(destination),
                    )
                }
                let result = sqlite3_backup_step(backup, -1)
                let finish = sqlite3_backup_finish(backup)
                guard result == SQLITE_DONE, finish == SQLITE_OK else {
                    throw StoreError.database(
                        "backup step/finish",
                        result == SQLITE_DONE ? finish : result,
                    )
                }
            }
        }
        // Core Data external binary storage is a sibling hidden support directory.
        let supportName = ".\(legacyURL.deletingPathExtension().lastPathComponent)_SUPPORT"
        let support = legacyURL.deletingLastPathComponent().appending(path: supportName)
        if files.fileExists(atPath: support.path) {
            try files.copyItem(at: support, to: directory.appending(path: ".default_SUPPORT"))
        }
        try Self.checkDatabase(target)
    }

    private static func checkDatabase(_ url: URL) throws {
        // WAL-mode copies may need SQLite to recreate their transient shared-memory files.
        try withDatabase(url, flags: SQLITE_OPEN_READWRITE) { database in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, "PRAGMA integrity_check", -1, &statement, nil) == SQLITE_OK else {
                throw StoreError.database("integrity prepare", sqlite3_errcode(database))
            }
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_ROW,
                  let value = sqlite3_column_text(statement, 0), String(cString: value) == "ok"
            else {
                throw StoreError.database("integrity result", sqlite3_errcode(database))
            }
        }
    }

    private static func withDatabase(_ url: URL, flags: Int32, operation: (OpaquePointer) throws -> Void) throws {
        var database: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &database, flags, nil)
        defer {
            if let database {
                sqlite3_close(database)
            }
        }
        guard result == SQLITE_OK, let database else {
            throw StoreError.database("open", result)
        }
        try operation(database)
    }

    enum StoreError: LocalizedError {
        case database(String, Int32), uncommittedGuest

        var errorDescription: String? {
            L10n.text("Couldn’t prepare local storage. Existing data has been preserved. Please try again.")
        }
    }
}
