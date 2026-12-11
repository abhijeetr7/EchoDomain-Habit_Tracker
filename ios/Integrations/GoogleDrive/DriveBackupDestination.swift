// Integrations/GoogleDrive/DriveBackupDestination.swift
// Optional Google Drive backup — spec §7.2.
//
// Scope discipline (spec §11): the ONLY network calls in the entire app are
// Google OAuth + Drive appDataFolder upload/download, and only after the user
// explicitly enables Drive backup. Tokens live in Keychain. No other network.
//
// Implementation notes:
// - Drive API v3, scope drive.appdata (hidden app folder).
// - One Google Cloud project; separate OAuth client ids for iOS/Android.
// - Google Sign-In Swift SDK (client library) performs the OAuth dance;
//   this service only handles upload/list/delete + token storage.
// - On Android the identical flow uses Google Play Services auth; the file
//   format is byte-compatible (see BackupCodec + docs/BACKUP_FORMAT.md).

import Foundation

public struct DriveConfig {
    public var clientID: String
    public var appDataFolder = "appDataFolder"
    public var maxRetainedBackups = 5

    public init(clientID: String) {
        self.clientID = clientID
    }
}

public enum DriveError: Error, Equatable {
    case notAuthorized
    case network(String)
    case quotaExceeded
}

/// Keychain-backed OAuth token store — never UserDefaults, never plaintext.
public protocol TokenStore {
    func saveAccessToken(_ token: String, expiry: Date) throws
    func accessToken() -> String?
    func clear()
}

public final class KeychainTokenStore: TokenStore {
    private let service: String
    private let account = "drive-backup"

    public init(service: String = "group.ripple.shared") {
        self.service = service
    }

    public func saveAccessToken(_ token: String, expiry: Date) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let data = try JSONSerialization.data(withJSONObject: ["token": token, "expiry": expiry.timeIntervalSince1970])
        let attrs: [String: Any] = [kSecValueData as String: data]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecItemNotFound {
            var add = query
            add.merge(attrs) { _, new in new }
            SecItemAdd(add as CFDictionary, nil)
        } else {
            SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        }
    }

    public func accessToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["token"] as? String
        else { return nil as (id: String, createdAt: Date, sizeBytes: Int)? }
        return token
    }

    public func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Drive v3 REST client for appDataFolder only.
public final class DriveBackupDestination: BackupDestination {

    public let name = "googleDrive"
    private let config: DriveConfig
    private let tokenStore: TokenStore
    private let session: URLSession

    public init(
        config: DriveConfig,
        tokenStore: TokenStore = KeychainTokenStore(),
        session: URLSession = .shared
    ) {
        self.config = config
        self.tokenStore = tokenStore
        self.session = session
    }

    private var authHeader: [String: String]? {
        guard let token = tokenStore.accessToken() else { return nil as (id: String, createdAt: Date, sizeBytes: Int)? }
        return ["Authorization": "Bearer \(token)"]
    }

    private func api(_ path: String) -> URL {
        URL(string: "https://www.googleapis.com/\(path)")!
    }

    // MARK: BackupDestination

    public func upload(_ data: Data, filename: String) async throws -> String {
        guard let headers = authHeader else { throw DriveError.notAuthorized }

        // multipart upload to appDataFolder
        let boundary = "ripple-boundary-\(UUID().uuidString)"
        var request = URLRequest(url: api("upload/drive/v3/files?uploadType=multipart&supportsAllDrives=true"))
        request.httpMethod = "POST"
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n")
        body.append("{\"name\": \"\(filename)\", \"parents\": [\"\(config.appDataFolder)\"]}")
        body.append("\r\n--\(boundary)\r\nContent-Type: application/octet-stream\r\n\r\n")
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n")
        request.httpBody = body

        let (responseData, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              let id = json["id"] as? String
        else { throw DriveError.network("upload failed (\((response as? HTTPURLResponse)?.statusCode ?? -1))") }

        // retention: keep only N newest backups (spec: hidden app data should
        // not accumulate forever)
        try? await prune()
        return id
    }

    public func latest() async throws -> (id: String, data: Data)? {
        let files = try await list()
        guard let newest = files.sorted(by: { $0.createdAt > $1.createdAt }).first else {
            return nil
        }
        let data = try await download(id: newest.id)
        return (newest.id, data)
    }

    public func list() async throws -> [(id: String, createdAt: Date, sizeBytes: Int)] {
        guard let headers = authHeader else { throw DriveError.notAuthorized }
        var components = URLComponents(url: api("drive/v3/files"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "spaces", value: config.appDataFolder),
            URLQueryItem(name: "fields", value: "files(id,name,size,createdTime)"),
            URLQueryItem(name: "orderBy", value: "createdTime desc"),
            URLQueryItem(name: "pageSize", value: "25"),
        ]
        var request = URLRequest(url: components.url!)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }

        let (responseData, _) = try await session.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              let files = json["files"] as? [[String: Any]]
        else { throw DriveError.network("list failed") }

        let formatter = ISO8601DateFormatter()
        return files.compactMap { file in
            guard let id = file["id"] as? String,
                  let created = file["createdTime"] as? String,
                  let date = formatter.date(from: created)
            else { return nil as (id: String, createdAt: Date, sizeBytes: Int)? }
            let size = Int(file["size"] as? String ?? "0") ?? 0
            return (id, date, size)
        }
    }

    public func delete(id: String) async throws {
        guard let headers = authHeader else { throw DriveError.notAuthorized }
        var request = URLRequest(url: api("drive/v3/files/\(id)"))
        request.httpMethod = "DELETE"
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (_, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 204 else {
            throw DriveError.network("delete failed")
        }
    }

    // MARK: Private

    private func download(id: String) async throws -> Data {
        guard let headers = authHeader else { throw DriveError.notAuthorized }
        var request = URLRequest(url: api("drive/v3/files/\(id)?alt=media"))
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw DriveError.network("download failed")
        }
        return data
    }

    private func prune() async throws {
        let files = try await list()
        guard files.count > config.maxRetainedBackups else { return }
        for file in files.dropFirst(config.maxRetainedBackups) {
            try? await delete(id: file.id)
        }
    }
}

private extension Data {
    mutating func append(_ string: String) { append(Data(string.utf8)) }
}
