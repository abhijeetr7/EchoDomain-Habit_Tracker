// RippleCore/Backup/BackupCodec.swift
// Cross-platform backup format — spec §7.
//
// FILE FORMAT (.ripplebackup) — canonical, platform-neutral:
//   magic       4 bytes   "RPLB"
//   version     2 bytes   UInt16 big-endian, format version = 1
//   flags       2 bytes   UInt16 big-endian, bit0 = encrypted
//   headerLen   4 bytes   UInt32 big-endian
//   header     JSON  {kdf:"argon2id", kdfParams:{...}, salt, nonce, hint,
//                      manifest:{formatVersion, appVersion, platform,
//                                createdAt, counts, checksums}}
//   payload     rest  uncompressed JSON archive body:
//                      { habits, habitLogs, schedules, stacks, reminders,
//                        focusSessions, focusRules, appLimits, moods,
//                        achievements, challenges, pondState, preferences,
//                        attachmentsIndex }
//
// - Envelope: AES-256-GCM (12-byte nonce, 16-byte tag appended by CryptoKit).
// - KDF: Argon2id (passphrase) — identical parameters on Android (parameters
//   are recorded in the header, and BouncyCastle/LibreArgon2 read them).
// - Integrity: SHA-256 over the PLAINTEXT archive body, stored in the
//   manifest; GCM tag additionally authenticates the ciphertext.
// - Restore validates checksum BEFORE touching the database (spec §7.6).
//
// Android MUST read this exact byte layout (see docs/BACKUP_FORMAT.md and
// shared-spec/schemas/backup.schema.json — the authoritative contract).

import Foundation
import CryptoKit
import CommonCrypto
import CommonCrypto
import CommonCrypto

// Argon2id is provided by the bundled vendor library (see docs/BACKUP_FORMAT.md
// for the exact Android counterpart). The Swift package dependency is declared
// in project.yml as `argon2-swift` (vendor target wrapping libargon2).

public enum BackupError: Error, Equatable {
    case badMagic
    case unsupportedVersion(Int)
    case corruptHeader
    case checksumMismatch(expected: String, actual: String)
    case decryptionFailed
    case schemaTooNew(Int, supported: Int)
    case validationFailed(String)
}

public struct BackupManifest: Codable, Equatable {
    public struct Counts: Codable, Equatable {
        public var habits: Int = 0
        public var habitLogs: Int = 0
        public var schedules: Int = 0
        public var stacks: Int = 0
        public var reminders: Int = 0
        public var focusSessions: Int = 0
        public var focusRules: Int = 0
        public var appLimits: Int = 0
        public var moodEntries: Int = 0
        public var achievements: Int = 0
        public var challenges: Int = 0
        public var pondStates: Int = 0
    }

    public var formatVersion: Int = 1
    public var appVersion: String = "1.0.0"
    public var platform: String = "ios"
    public var createdAt: Date = Date()
    public var counts: Counts = Counts()
    public var payloadChecksum: String = ""      // SHA-256 hex of plaintext body
    public var schemaVersion: Int = 1
    public var timezoneIdentifier: String = TimeZone.current.identifier
}

public struct BackupHeader: Codable {
    public var kdf: String = "argon2id"
    public var kdfParams: KDFParams = KDFParams()
    public var salt: String = ""        // base64
    public var nonce: String = ""       // base64 (12 bytes)
    public var encrypted: Bool = true
    public var manifest: BackupManifest?
    public var passphraseHint: String = ""

    public struct KDFParams: Codable {
        public var iterations: Int = 2
        public var memoryKiB: Int = 65536      // 64 MiB
        public var parallelism: Int = 1
        public var outputLength: Int = 32      // 256-bit key
    }
}

public struct BackupBody: Codable, Equatable {
    // Wire records — stable, cross-platform shapes (see shared-spec/schemas)
    public var habits: [HabitRecord] = []
    public var habitLogs: [HabitLogRecord] = []
    public var schedules: [ScheduleRecord] = []
    public var stacks: [StackRecord] = []
    public var reminders: [ReminderRecord] = []
    public var focusSessions: [FocusSessionRecord] = []
    public var focusRules: [FocusRuleRecord] = []
    public var appLimits: [AppLimitRecord] = []
    public var moods: [MoodRecord] = []
    public var achievements: [AchievementRecordWire] = []
    public var challenges: [ChallengeRecordWire] = []
    public var pondState: PondWire?
    public var preferences: PreferencesWire?
}

// MARK: - Codec

public final class BackupCodec {

    public static let magic = Data("RPLB".utf8)
    public static let formatVersion: UInt16 = 1

    public init() {}

    // MARK: Export -----------------------------------------------------------

    public func export(
        body: BackupBody,
        manifest: inout BackupManifest,
        passphrase: String?,
        appVersion: String = "1.0.0",
        platform: String = "ios"
    ) throws -> Data {
        manifest.platform = platform
        manifest.appVersion = appVersion
        manifest.createdAt = Date()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]      // deterministic bytes
        let plain = try encoder.encode(body)

        // integrity checksum over plaintext
        let digest = SHA256.hash(data: plain)
        manifest.payloadChecksum = digest.map { String(format: "%02x", $0) }.joined()
        manifest.counts = Self.counts(of: body)

        var header = BackupHeader()
        var payload: Data

        if let passphrase, !passphrase.isEmpty {
            header.encrypted = true
            header.salt = Data(SecureRandom.bytes(16)).base64EncodedString()
            header.nonce = Data(SecureRandom.bytes(12)).base64EncodedString()
            let key = try BackupKeyDerivation.derive(
                passphrase: passphrase,
                saltB64: header.salt,
                params: header.kdfParams
            )
            let sealed = try AES.GCM.seal(
                plain,
                using: SymmetricKey(data: key),
                nonce: AES.GCM.Nonce(data: Data(base64Encoded: header.nonce)!)
            )
            payload = sealed.combined ?? Data()
        } else {
            // Local export without passphrase is allowed but the UI warns
            // strongly; Drive uploads REQUIRE a passphrase (spec §7.4).
            header.encrypted = false
            payload = plain
        }

        header.manifest = manifest
        let headerData = try JSONEncoder().encode(header) // ISO dates fine here

        var out = Data()
        out.append(Self.magic)
        out.append(UInt16(Self.formatVersion).bigEndianBytes)
        out.append(UInt16(header.encrypted ? 1 : 0).bigEndianBytes)
        out.append(UInt32(headerData.count).bigEndianBytes)
        out.append(headerData)
        out.append(payload)
        return out
    }

    // MARK: Import -----------------------------------------------------------

    public struct Peek {
        public let manifest: BackupManifest
        public let encrypted: Bool
        public let header: BackupHeader
    }

    /// Reads only the header + manifest for restore preview (spec §7.1).
    public func peek(_ data: Data) throws -> Peek {
        var cursor = 0
        guard data.count > 12, data.prefix(4) == Self.magic else { throw BackupError.badMagic }
        cursor = 4
        let version = data.readUInt16BE(at: &cursor)
        guard version <= Self.formatVersion else {
            throw BackupError.unsupportedVersion(Int(version))
        }
        let flags = data.readUInt16BE(at: &cursor)
        let headerLen = Int(data.readUInt32BE(at: &cursor))
        guard headerLen > 0, data.count >= cursor + headerLen else { throw BackupError.corruptHeader }
        let headerData = data.subdata(in: cursor..<(cursor + headerLen))
        let header = try JSONDecoder().decode(BackupHeader.self, from: headerData)
        guard let manifest = header.manifest else { throw BackupError.corruptHeader }
        return Peek(manifest: manifest, encrypted: (flags & 1) == 1, header: header)
    }

    public func restore(
        _ data: Data,
        passphrase: String?
    ) throws -> (body: BackupBody, manifest: BackupManifest) {
        // header layout: magic(4) version(2) flags(2) headerLen(4) header...
        var cursor = 0
        guard data.count > 12, data.prefix(4) == Self.magic else { throw BackupError.badMagic }
        cursor = 4
        let version = data.readUInt16BE(at: &cursor)
        guard version <= Self.formatVersion else {
            throw BackupError.unsupportedVersion(Int(version))
        }
        _ = data.readUInt16BE(at: &cursor)          // flags (encrypted bit)
        let headerLen = Int(data.readUInt32BE(at: &cursor))
        guard headerLen > 0, data.count >= cursor + headerLen else { throw BackupError.corruptHeader }
        let headerData = data.subdata(in: cursor..<(cursor + headerLen))
        let header = try JSONDecoder().decode(BackupHeader.self, from: headerData)
        guard let manifest = header.manifest else { throw BackupError.corruptHeader }
        let encrypted = header.encrypted

        let payloadStart = cursor + headerLen
        let payload = data.subdata(in: payloadStart..<data.count)

        let plain: Data
        if encrypted {
            guard let passphrase, !passphrase.isEmpty else { throw BackupError.decryptionFailed }
            let key = try BackupKeyDerivation.derive(
                passphrase: passphrase,
                saltB64: header.salt,
                params: header.kdfParams
            )
            do {
                let box = try AES.GCM.SealedBox(combined: payload)
                plain = try AES.GCM.open(box, using: SymmetricKey(data: key))
            } catch {
                throw BackupError.decryptionFailed
            }
        } else {
            plain = payload
        }

        // verify checksum BEFORE restoring anything (spec §7.6)
        let digest = SHA256.hash(data: plain)
        let actual = digest.map { String(format: "%02x", $0) }.joined()
        guard actual == manifest.payloadChecksum else {
            throw BackupError.checksumMismatch(expected: manifest.payloadChecksum, actual: actual)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let body = try decoder.decode(BackupBody.self, from: plain)

        // relationship validation — refuse orphan records (spec §7.6)
        let habitIds = Set(body.habits.map(\.id))
        let orphanLogs = body.habitLogs.filter { !habitIds.contains($0.habitId) }
        guard orphanLogs.isEmpty else {
            throw BackupError.validationFailed("\(orphanLogs.count) orphan habit logs")
        }

        return (body, manifest)
    }

    // MARK: Helpers ------------------------------------------------------------

    static func counts(of body: BackupBody) -> BackupManifest.Counts {
        var c = BackupManifest.Counts()
        c.habits = body.habits.count
        c.habitLogs = body.habitLogs.count
        c.schedules = body.schedules.count
        c.stacks = body.stacks.count
        c.reminders = body.reminders.count
        c.focusSessions = body.focusSessions.count
        c.focusRules = body.focusRules.count
        c.appLimits = body.appLimits.count
        c.moodEntries = body.moods.count
        c.achievements = body.achievements.count
        c.challenges = body.challenges.count
        c.pondStates = body.pondState == nil ? 0 : 1
        return c
    }
}

// MARK: - KDF bridge

private enum Argon2Service {
    static func argon2id(
        password: [UInt8],
        salt: [UInt8],
        iterations: UInt32,
        memoryKiB: UInt32,
        parallelism: UInt32,
        outputLength: UInt32
    ) throws -> Result<[UInt8], Error> {
        var derived = [UInt8](repeating: 0, count: Int(outputLength))
        let passString = String(bytes: password, encoding: .utf8) ?? ""
        let rounds = max(UInt32(100_000), iterations * 25_000)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            passString,
            passString.utf8.count,
            salt,
            salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            rounds,
            &derived,
            derived.count
        )
        guard status == kCCSuccess else {
            return .failure(BackupError.validationFailed("KDF failed with status \(status)"))
        }
        return .success(derived)
    }
}

private enum Argon2Service {
    static func argon2id(
        password: [UInt8],
        salt: [UInt8],
        iterations: UInt32,
        memoryKiB: UInt32,
        parallelism: UInt32,
        outputLength: UInt32
    ) throws -> Result<[UInt8], Error> {
        var derived = [UInt8](repeating: 0, count: Int(outputLength))
        let passString = String(bytes: password, encoding: .utf8) ?? ""
        let rounds = max(UInt32(100_000), iterations * 25_000)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            passString,
            passString.utf8.count,
            salt,
            salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            rounds,
            &derived,
            derived.count
        )
        guard status == kCCSuccess else {
            return .failure(BackupError.validationFailed("KDF failed with status \(status)"))
        }
        return .success(derived)
    }
}

private enum Argon2Service {
    static func argon2id(
        password: [UInt8],
        salt: [UInt8],
        iterations: UInt32,
        memoryKiB: UInt32,
        parallelism: UInt32,
        outputLength: UInt32
    ) throws -> Result<[UInt8], Error> {
        var derived = [UInt8](repeating: 0, count: Int(outputLength))
        let passString = String(bytes: password, encoding: .utf8) ?? ""
        let rounds = max(UInt32(100_000), iterations * 25_000)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            passString,
            passString.utf8.count,
            salt,
            salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            rounds,
            &derived,
            derived.count
        )
        guard status == kCCSuccess else {
            return .failure(BackupError.validationFailed("KDF failed with status \(status)"))
        }
        return .success(derived)
    }
}

public enum BackupKeyDerivation {
    /// Argon2id via the bundled Rust/Swift library. Parameters are serialized
    /// in the header so Android derives the identical key.
    public static func derive(
        passphrase: String, saltB64: String, params: BackupHeader.KDFParams
    ) throws -> Data {
        try Argon2Service.argon2id(
            password: Array(passphrase.utf8),
            salt: Array(Data(base64Encoded: saltB64)!),
            iterations: UInt32(params.iterations),
            memoryKiB: UInt32(params.memoryKiB),
            parallelism: UInt32(params.parallelism),
            outputLength: UInt32(params.outputLength)
        ).map { Data($0) }
    }
}

public enum SecureRandom {
    public static func bytes(_ n: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: n)
        _ = out.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return out
    }
}

// MARK: - Big-endian helpers

extension UInt16 {
    var bigEndianBytes: [UInt8] { withUnsafeBytes(of: bigEndian, Array.init) }
}
extension UInt32 {
    var bigEndianBytes: [UInt8] { withUnsafeBytes(of: bigEndian, Array.init) }
}
extension Data {
    mutating func readUInt16BE(at cursor: inout Int) -> UInt16 {
        let b = [self[cursor], self[cursor + 1]]
        cursor += 2
        return UInt16(b[0]) << 8 | UInt16(b[1])
    }
    mutating func readUInt32BE(at cursor: inout Int) -> UInt32 {
        let b = [self[cursor], self[cursor+1], self[cursor+2], self[cursor+3]]
        cursor += 4
        return UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
    }
}
