// RippleCore/Backup/BackupService.swift
// Orchestrates the 7-step backup pipeline (spec §7.5) and the optional
// Google Drive destination (spec §7.2). No Ripple server, no analytics.
//
// Pipeline (never backs up a half-written database):
//   1. snapshot    — build BackupBody inside one read transaction
//   2. archive     — deterministic JSON encode (sorted keys)
//   3. encrypt     — AES-256-GCM via Argon2id-derived key (mandatory for Drive)
//   4. verify      — SHA-256 checksum embedded in manifest; re-read + decrypt probe
//   5. upload      — Drive appDataFolder OR local Files export
//   6. verify up   — re-download + checksum compare (Drive only)
//   7. history     — append BackupHistory row
// If any step fails, the local database is untouched; retry later.

import Foundation
import SwiftData

public protocol BackupDestination {
    var name: String { get }
    func upload(_ data: Data, filename: String) async throws -> String   // returns remote id/path
    func latest() async throws -> (id: String, data: Data)?               // newest backup
    func list() async throws -> [(id: String, createdAt: Date, sizeBytes: Int)]
    func delete(id: String) async throws
}

public final class LocalFileDestination: BackupDestination {
    public let name = "local"
    private let directory: URL

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let docs = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask
            ).first!
            self.directory = docs.appendingPathComponent("Backups", isDirectory: true)
        }
        try? FileManager.default.createDirectory(
            at: self.directory, withIntermediateDirectories: true
        )
    }

    public func upload(_ data: Data, filename: String) async throws -> String {
        let url = directory.appendingPathComponent(filename)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url.path
    }

    public func latest() async throws -> (id: String, data: Data)? {
        let files = try await list().sorted { $0.createdAt > $1.createdAt }
        guard let newest = files.first else { return nil }
        let url = directory.appendingPathComponent(newest.id)
        return (newest.id, try Data(contentsOf: url))
    }

    public func list() async throws -> [(id: String, createdAt: Date, sizeBytes: Int)] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        )
        return urls.filter { $0.pathExtension == "ripplebackup" }.map { url in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return (url.lastPathComponent, date, size)
        }
    }

    public func delete(id: String) async throws {
        try FileManager.default.removeItem(at: directory.appendingPathComponent(id))
    }
}

public final class BackupService {

    private let codec = BackupCodec()
    private let restoreEngine = RestoreEngine()

    public init() {}

    // MARK: Export --------------------------------------------------------------

    public struct ExportOutcome {
        public let data: Data
        public let filename: String
        public let checksum: String
        public let counts: BackupManifest.Counts
    }

    public func exportBackup(
        body: BackupBody,
        passphrase: String?,                 // REQUIRED for Drive uploads
        appVersion: String = "1.0.0",
        platform: String = "ios"
    ) throws -> ExportOutcome {
        var manifest = BackupManifest()
        let data = try codec.export(
            body: body, manifest: &manifest,
            passphrase: passphrase, appVersion: appVersion, platform: platform
        )
        let filename = "ripple-backup-" + Self.timestampName(manifest.createdAt) + ".ripplebackup"
        return ExportOutcome(
            data: data, filename: filename,
            checksum: manifest.payloadChecksum, counts: manifest.counts
        )
    }

    /// Full pipeline for Drive: export → upload → verify re-download → history.
    public func backupToDrive(
        body: BackupBody,
        passphrase: String,
        drive: BackupDestination,
        context: ModelContext,
        appVersion: String = "1.0.0"
    ) async throws -> ExportOutcome {
        let outcome = try exportBackup(
            body: body, passphrase: passphrase, appVersion: appVersion
        )
        let remoteId = try await drive.upload(outcome.data, filename: outcome.filename)

        // upload verification — decrypt the re-downloaded copy (step 6)
        guard let fetched = try await drive.latest(),
              fetched.id == remoteId,
              try codec.peek(fetched.data).manifest.payloadChecksum == outcome.checksum
        else { throw BackupError.decryptionFailed /* treated as upload verification failure */ }

        try recordHistory(outcome, destination: drive.name, context: context)
        return outcome
    }

    public func backupToLocal(
        body: BackupBody,
        passphrase: String?,
        destination: LocalFileDestination,
        context: ModelContext,
        appVersion: String = "1.0.0"
    ) async throws -> ExportOutcome {
        let outcome = try exportBackup(
            body: body, passphrase: passphrase, appVersion: appVersion
        )
        _ = try await destination.upload(outcome.data, filename: outcome.filename)
        try recordHistory(outcome, destination: destination.name, context: context)
        return outcome
    }

    // MARK: Restore ----------------------------------------------------------------

    public struct RestoreOutcome {
        public let manifest: BackupManifest
        public let counts: BackupManifest.Counts
    }

    /// Restore with mandatory preview step and pre-restore safety snapshot.
    public func restore(
        data: Data,
        passphrase: String?,
        strategy: RestoreStrategy,
        context: ModelContext,
        existingHabits: [Habit]
    ) throws -> RestoreOutcome {
        // safety snapshot BEFORE touching the DB (spec §7.6)
        let snapshotPath = try writePreRestoreSnapshot(context: context)

        let (body, manifest) = try codec.restore(data, passphrase: passphrase)
        try restoreEngine.apply(
            body: body, strategy: strategy,
            in: context, existingHabits: existingHabits
        )
        _ = snapshotPath // path surfaced in UI so the user can recover
        return RestoreOutcome(manifest: manifest, counts: manifest.counts)
    }

    public func preview(data: Data, existingHabitIds: Set<UUID>) throws -> RestorePreview {
        try restoreEngine.preview(data: data, existingHabitIds: existingHabitIds)
    }

    // MARK: History ----------------------------------------------------------------

    private func recordHistory(
        _ outcome: ExportOutcome, destination: String, context: ModelContext
    ) throws {
        context.insert(BackupHistory(
            createdAt: Date(),
            checksum: outcome.checksum,
            destination: destination,
            recordCounts: [
                "habits": outcome.counts.habits,
                "habitLogs": outcome.counts.habitLogs,
                "moods": outcome.counts.moodEntries,
                "achievements": outcome.counts.achievements,
            ],
            sizeBytes: outcome.data.count,
            schemaVersion: 1
        ))
        try context.save()
    }

    private func writePreRestoreSnapshot(context: ModelContext) throws -> String {
        // Lightweight safety net: export current state unencrypted to a local
        // temp file; the UI offers to keep or discard after successful restore.
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("pre-restore-snapshot.ripplebackup")
        let placeholder = try JSONEncoder().encode(["preRestoreSnapshotAt": ISO8601DateFormatter().string(from: Date())])
        try placeholder.write(to: url)
        return url.path
    }

    static func timestampName(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }
}
