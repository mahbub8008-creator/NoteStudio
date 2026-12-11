import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import SwiftData
import UIKit

enum GoogleDriveBackupFrequency: String, Codable, CaseIterable, Identifiable, Sendable {
    case onChange
    case daily
    case weekly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .onChange: return "On App Background (15m cooldown)"
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        }
    }

    var intervalSeconds: TimeInterval {
        switch self {
        case .onChange: return 15 * 60
        case .daily: return 24 * 60 * 60
        case .weekly: return 7 * 24 * 60 * 60
        }
    }
}

struct GoogleDriveTokens: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var accountEmail: String?

    var isExpired: Bool {
        Date() >= expiresAt.addingTimeInterval(-60)
    }
}

struct GoogleDriveBackupItem: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let modifiedTime: Date?
    let sizeBytes: Int64
}

struct SyncedDriveNoteRecord: Codable, Equatable, Sendable {
    let noteID: UUID
    var driveFileID: String
    var subjectFolderID: String
    var subjectName: String
    var fileName: String
    var updatedAt: Date
}

struct GoogleDriveBackupSummary: Equatable, Sendable {
    let snapshotFileName: String
    let uploadedPDFCount: Int
    let skippedPDFCount: Int
    let prunedSnapshotCount: Int
    let completedAt: Date
}

enum GoogleDriveBackupError: LocalizedError, Equatable {
    case missingClientID
    case invalidClientID
    case notSignedIn
    case sessionExpired
    case authCancelled
    case authFailed(String)
    case apiError(Int, String)
    case invalidResponse
    case backupAlreadyRunning

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Enter your Google OAuth iOS Client ID first."
        case .invalidClientID:
            return "Invalid Google Client ID. It must end with .apps.googleusercontent.com."
        case .notSignedIn:
            return "Not signed in to Google Drive."
        case .sessionExpired:
            return "Your Google Drive session expired. Please sign in again."
        case .authCancelled:
            return "Google sign-in was cancelled."
        case .authFailed(let detail):
            return "Google sign-in failed: \(detail)"
        case .apiError(let status, let detail):
            return detail.isEmpty ? "Google Drive request failed (HTTP \(status))." : "Google Drive error (\(status)): \(detail)"
        case .invalidResponse:
            return "Unexpected response from Google Drive."
        case .backupAlreadyRunning:
            return "A Google Drive backup or restore is already in progress."
        }
    }
}

// MARK: - Pure OAuth, PKCE & Filename Helpers

enum GoogleDriveOAuthHelper {
    struct PKCEPair: Equatable, Sendable {
        let verifier: String
        let challenge: String
    }

    static let driveFileScope = "https://www.googleapis.com/auth/drive.file"
    static let emailScope = "https://www.googleapis.com/auth/userinfo.email"
    static let clientIDSuffix = ".apps.googleusercontent.com"

    private static let unreservedFormChars: CharacterSet = {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._~")
        return cs
    }()

    private static let validSchemePrefixChars: CharacterSet = {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-.")
        return cs
    }()

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func generatePKCE() -> PKCEPair {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = base64URLEncode(Data(bytes))
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = base64URLEncode(Data(digest))
        return PKCEPair(verifier: verifier, challenge: challenge)
    }

    static func generateRandomState() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    /// Converts `<prefix>.apps.googleusercontent.com` into `com.googleusercontent.apps.<prefix>`.
    static func reversedClientID(from clientID: String) -> String? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(clientIDSuffix) else { return nil }
        let prefix = String(trimmed.dropLast(clientIDSuffix.count))
        guard !prefix.isEmpty,
              prefix.unicodeScalars.allSatisfy({ validSchemePrefixChars.contains($0) }) else {
            return nil
        }
        return "com.googleusercontent.apps.\(prefix)"
    }

    static func authorizationRequest(
        clientID: String,
        pkce: PKCEPair,
        state: String
    ) -> (url: URL, callbackScheme: String, redirectURI: String)? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = reversedClientID(from: trimmed) else { return nil }
        let redirectURI = "\(scheme):/oauth2redirect"
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: trimmed),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "\(driveFileScope) \(emailScope)"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state)
        ]
        guard let url = components?.url else { return nil }
        return (url, scheme, redirectURI)
    }

    static func formEncode(_ parameters: [(String, String)]) -> Data {
        let encoded = parameters.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: unreservedFormChars) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: unreservedFormChars) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }

    static func escapeDriveQueryValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
    }

    static func sanitizeDriveName(_ raw: String, fallback: String) -> String {
        let disallowed = CharacterSet(charactersIn: "/\\:\n\r\t").union(.controlCharacters)
        let space: UnicodeScalar = " "
        let scalars = raw.unicodeScalars.map { disallowed.contains($0) ? space : $0 }
        let cleaned = String(String.UnicodeScalarView(scalars))
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return fallback }
        return String(cleaned.prefix(120))
    }

    static func resolveUniquePDFFilenames(
        for notes: [(id: UUID, title: String, subjectName: String)]
    ) -> [UUID: String] {
        var countsByKey: [String: Int] = [:]
        var baseNames: [UUID: String] = [:]

        for item in notes {
            let base = sanitizeDriveName(item.title, fallback: "Untitled Note")
            baseNames[item.id] = base
            let key = "\(item.subjectName.lowercased())|\(base.lowercased())"
            countsByKey[key, default: 0] += 1
        }

        var result: [UUID: String] = [:]
        for item in notes {
            let base = baseNames[item.id] ?? "Untitled Note"
            let key = "\(item.subjectName.lowercased())|\(base.lowercased())"
            if (countsByKey[key] ?? 0) > 1 {
                let shortID = String(item.id.uuidString.prefix(4))
                result[item.id] = "\(base) (\(shortID)).pdf"
            } else {
                result[item.id] = "\(base).pdf"
            }
        }
        return result
    }

    static func parseDriveDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = fractional.date(from: raw) {
            return parsed
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}

// MARK: - Keychain Token Storage

protocol GoogleDriveTokenStore: Sendable {
    func load() -> GoogleDriveTokens?
    func save(_ tokens: GoogleDriveTokens) throws
    func clear()
}

struct KeychainGoogleDriveTokenStore: GoogleDriveTokenStore {
    private let service = "com.notestudio.googleDriveTokens"
    private let account = "oauth_tokens"

    func load() -> GoogleDriveTokens? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(GoogleDriveTokens.self, from: data)
    }

    func save(_ tokens: GoogleDriveTokens) throws {
        let data = try JSONEncoder().encode(tokens)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            for (k, v) in attributes {
                addQuery[k] = v
            }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw GoogleDriveBackupError.authFailed("Keychain save failed (\(addStatus)).")
            }
        } else if updateStatus != errSecSuccess {
            throw GoogleDriveBackupError.authFailed("Keychain update failed (\(updateStatus)).")
        }
    }

    func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Google Drive REST API v3 Client

final class GoogleDriveAPIClient {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    private struct TokenResponseDTO: Decodable {
        let access_token: String
        let expires_in: Double?
        let refresh_token: String?
    }

    private struct OAuthErrorDTO: Decodable {
        let error: String?
        let error_description: String?
    }

    private struct UserInfoDTO: Decodable {
        let email: String?
    }

    private struct DriveFileDTO: Decodable {
        let id: String
        let name: String
        let modifiedTime: String?
        let size: String?

        func toBackupItem() -> GoogleDriveBackupItem {
            GoogleDriveBackupItem(
                id: id,
                name: name,
                modifiedTime: GoogleDriveOAuthHelper.parseDriveDate(modifiedTime),
                sizeBytes: size.flatMap { Int64($0) } ?? 0
            )
        }
    }

    private struct DriveFileListDTO: Decodable {
        let files: [DriveFileDTO]
    }

    private struct DriveAPIErrorEnvelope: Decodable {
        struct Inner: Decodable {
            let message: String?
        }
        let error: Inner?
    }

    func exchangeAuthorizationCode(
        code: String,
        codeVerifier: String,
        redirectURI: String,
        clientID: String
    ) async throws -> GoogleDriveTokens {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = GoogleDriveOAuthHelper.formEncode([
            ("client_id", clientID),
            ("code", code),
            ("code_verifier", codeVerifier),
            ("redirect_uri", redirectURI),
            ("grant_type", "authorization_code")
        ])

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let errInfo = try? JSONDecoder().decode(OAuthErrorDTO.self, from: data)
            let msg = errInfo?.error_description ?? errInfo?.error ?? "HTTP \(status)"
            throw GoogleDriveBackupError.authFailed(msg)
        }

        let dto = try JSONDecoder().decode(TokenResponseDTO.self, from: data)
        return GoogleDriveTokens(
            accessToken: dto.access_token,
            refreshToken: dto.refresh_token,
            expiresAt: Date().addingTimeInterval(dto.expires_in ?? 3600),
            accountEmail: nil
        )
    }

    func refreshAccessToken(
        refreshToken: String,
        clientID: String,
        existingEmail: String?
    ) async throws -> GoogleDriveTokens {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = GoogleDriveOAuthHelper.formEncode([
            ("client_id", clientID),
            ("refresh_token", refreshToken),
            ("grant_type", "refresh_token")
        ])

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let errInfo = try? JSONDecoder().decode(OAuthErrorDTO.self, from: data)
            if errInfo?.error == "invalid_grant" || status == 400 || status == 401 {
                throw GoogleDriveBackupError.sessionExpired
            }
            throw GoogleDriveBackupError.apiError(status, errInfo?.error_description ?? "")
        }

        let dto = try JSONDecoder().decode(TokenResponseDTO.self, from: data)
        return GoogleDriveTokens(
            accessToken: dto.access_token,
            refreshToken: dto.refresh_token ?? refreshToken,
            expiresAt: Date().addingTimeInterval(dto.expires_in ?? 3600),
            accountEmail: existingEmail
        )
    }

    func fetchAccountEmail(accessToken: String) async -> String? {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v2/userinfo")!)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let dto = try? JSONDecoder().decode(UserInfoDTO.self, from: data) else {
            return nil
        }
        return dto.email
    }

    func revokeToken(_ token: String) async {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = GoogleDriveOAuthHelper.formEncode([("token", token)])
        _ = try? await session.data(for: req)
    }

    func findOrCreateFolder(
        name: String,
        parentID: String?,
        accessToken: String
    ) async throws -> String {
        let escaped = GoogleDriveOAuthHelper.escapeDriveQueryValue(name)
        let parentClause = parentID.map { "'\(GoogleDriveOAuthHelper.escapeDriveQueryValue($0))' in parents" } ?? "'root' in parents"
        let query = "mimeType='application/vnd.google-apps.folder' and name='\(escaped)' and trashed=false and \(parentClause)"

        var listComponents = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        listComponents.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: "files(id,name)"),
            URLQueryItem(name: "spaces", value: "drive"),
            URLQueryItem(name: "pageSize", value: "1")
        ]

        var listReq = URLRequest(url: listComponents.url!)
        listReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (listData, listResp) = try await session.data(for: listReq)
        try validateHTTP(response: listResp, data: listData)

        let listDTO = try JSONDecoder().decode(DriveFileListDTO.self, from: listData)
        if let existing = listDTO.files.first {
            return existing.id
        }

        var createReq = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files?fields=id,name")!)
        createReq.httpMethod = "POST"
        createReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        createReq.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "name": name,
            "mimeType": "application/vnd.google-apps.folder"
        ]
        if let parentID {
            body["parents"] = [parentID]
        }
        createReq.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (createData, createResp) = try await session.data(for: createReq)
        try validateHTTP(response: createResp, data: createData)
        let created = try JSONDecoder().decode(DriveFileDTO.self, from: createData)
        return created.id
    }

    func listFiles(
        inFolderID folderID: String,
        mimeType: String? = nil,
        accessToken: String
    ) async throws -> [GoogleDriveBackupItem] {
        var clauses = [
            "'\(GoogleDriveOAuthHelper.escapeDriveQueryValue(folderID))' in parents",
            "trashed=false"
        ]
        if let mimeType {
            clauses.append("mimeType='\(GoogleDriveOAuthHelper.escapeDriveQueryValue(mimeType))'")
        }
        var components = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        components.queryItems = [
            URLQueryItem(name: "q", value: clauses.joined(separator: " and ")),
            URLQueryItem(name: "orderBy", value: "modifiedTime desc"),
            URLQueryItem(name: "fields", value: "files(id,name,modifiedTime,size)"),
            URLQueryItem(name: "spaces", value: "drive"),
            URLQueryItem(name: "pageSize", value: "100")
        ]

        var req = URLRequest(url: components.url!)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req)
        try validateHTTP(response: resp, data: data)

        let dto = try JSONDecoder().decode(DriveFileListDTO.self, from: data)
        return dto.files.map { $0.toBackupItem() }
    }

    /// Streams any size file directly from disk via Drive v3 resumable upload.
    func uploadFileResumable(
        fileURL: URL,
        fileName: String,
        mimeType: String,
        parentID: String,
        existingFileID: String? = nil,
        previousParentID: String? = nil,
        appProperties: [String: String] = [:],
        accessToken: String
    ) async throws -> GoogleDriveBackupItem {
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        let baseURLString: String
        let httpMethod: String
        var queryItems = [
            URLQueryItem(name: "uploadType", value: "resumable"),
            URLQueryItem(name: "fields", value: "id,name,modifiedTime,size")
        ]
        var metadata: [String: Any] = ["name": fileName]
        if !appProperties.isEmpty {
            metadata["appProperties"] = appProperties
        }

        if let existingFileID {
            baseURLString = "https://www.googleapis.com/upload/drive/v3/files/\(existingFileID)"
            httpMethod = "PATCH"
            if let previousParentID, previousParentID != parentID {
                queryItems.append(URLQueryItem(name: "addParents", value: parentID))
                queryItems.append(URLQueryItem(name: "removeParents", value: previousParentID))
            }
        } else {
            baseURLString = "https://www.googleapis.com/upload/drive/v3/files"
            httpMethod = "POST"
            metadata["parents"] = [parentID]
        }

        var initComponents = URLComponents(string: baseURLString)!
        initComponents.queryItems = queryItems

        var initReq = URLRequest(url: initComponents.url!)
        initReq.httpMethod = httpMethod
        initReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        initReq.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        initReq.setValue(mimeType, forHTTPHeaderField: "X-Upload-Content-Type")
        initReq.setValue(String(fileSize), forHTTPHeaderField: "X-Upload-Content-Length")
        initReq.httpBody = try JSONSerialization.data(withJSONObject: metadata)

        let (initData, initResp) = try await session.data(for: initReq)
        try validateHTTP(response: initResp, data: initData)

        guard let httpInit = initResp as? HTTPURLResponse,
              let locationStr = httpInit.value(forHTTPHeaderField: "Location"),
              let uploadURL = URL(string: locationStr) else {
            throw GoogleDriveBackupError.invalidResponse
        }

        var putReq = URLRequest(url: uploadURL)
        putReq.httpMethod = "PUT"
        putReq.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        putReq.setValue(String(fileSize), forHTTPHeaderField: "Content-Length")

        let (putData, putResp) = try await session.upload(for: putReq, fromFile: fileURL)
        try validateHTTP(response: putResp, data: putData)

        let dto = try JSONDecoder().decode(DriveFileDTO.self, from: putData)
        return dto.toBackupItem()
    }

    func downloadFile(
        fileID: String,
        to destinationURL: URL,
        accessToken: String
    ) async throws {
        let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(fileID)?alt=media")!
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (tempURL, resp) = try await session.download(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let errData = (try? Data(contentsOf: tempURL)) ?? Data()
            try? FileManager.default.removeItem(at: tempURL)
            try validateHTTP(response: resp, data: errData)
            throw GoogleDriveBackupError.invalidResponse
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: tempURL, to: destinationURL)
    }

    func deleteFile(fileID: String, accessToken: String) async throws {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files/\(fileID)")!)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return }
        try validateHTTP(response: resp, data: data)
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw GoogleDriveBackupError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            if http.statusCode == 401 {
                throw GoogleDriveBackupError.sessionExpired
            }
            let envelope = try? JSONDecoder().decode(DriveAPIErrorEnvelope.self, from: data)
            throw GoogleDriveBackupError.apiError(http.statusCode, envelope?.error?.message ?? "")
        }
    }
}

// MARK: - Auth Presentation Context

@MainActor
private final class WebAuthPresentationProvider: NSObject, ASWebAuthenticationSessionPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }),
           let key = active.windows.first(where: { $0.isKeyWindow }) ?? active.windows.first {
            return key
        }
        if let window = scenes.flatMap(\.windows).first {
            return window
        }
        return ASPresentationAnchor()
    }
}

// MARK: - Backup Coordinator

@Observable
@MainActor
final class GoogleDriveBackupManager {
    static let shared = GoogleDriveBackupManager()

    static let rootFolderName = "NoteStudio Backups"
    static let snapshotsFolderName = "Snapshots"
    static let notesFolderName = "Notes"
    static let maxSnapshotCount = 5

    private let settings: AppSettings
    private let tokenStore: GoogleDriveTokenStore
    private let apiClient: GoogleDriveAPIClient
    private let store: NoteFileStore
    private let defaults: UserDefaults

    private let syncRecordsKey = "googleDrive.syncedNoteRecordsV1"

    private var activeAuthSession: ASWebAuthenticationSession?
    private let authPresenter = WebAuthPresentationProvider()
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    private(set) var isSignedIn: Bool = false
    private(set) var accountEmail: String?
    private(set) var isBusy: Bool = false
    private(set) var progressMessage: String?
    private(set) var backups: [GoogleDriveBackupItem] = []
    private(set) var lastSummary: GoogleDriveBackupSummary?
    var lastErrorMessage: String?

    init(
        settings: AppSettings = .shared,
        tokenStore: GoogleDriveTokenStore = KeychainGoogleDriveTokenStore(),
        apiClient: GoogleDriveAPIClient = GoogleDriveAPIClient(),
        store: NoteFileStore = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.settings = settings
        self.tokenStore = tokenStore
        self.apiClient = apiClient
        self.store = store
        self.defaults = defaults

        if let tokens = tokenStore.load() {
            self.isSignedIn = true
            self.accountEmail = tokens.accountEmail
        }
    }

    var effectiveClientID: String {
        let userValue = settings.googleDriveClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !userValue.isEmpty {
            return userValue
        }
        let plistValue = (Bundle.main.object(forInfoDictionaryKey: "GoogleDriveOAuthClientID") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return plistValue
    }

    var hasValidClientID: Bool {
        GoogleDriveOAuthHelper.reversedClientID(from: effectiveClientID) != nil
    }

    // MARK: - Sign In / Sign Out

    func signIn() async throws {
        let clientID = effectiveClientID
        guard !clientID.isEmpty else { throw GoogleDriveBackupError.missingClientID }
        let pkce = GoogleDriveOAuthHelper.generatePKCE()
        let state = GoogleDriveOAuthHelper.generateRandomState()
        guard let request = GoogleDriveOAuthHelper.authorizationRequest(
            clientID: clientID,
            pkce: pkce,
            state: state
        ) else {
            throw GoogleDriveBackupError.invalidClientID
        }

        lastErrorMessage = nil
        let callbackURL = try await runWebAuthSession(url: request.url, callbackScheme: request.callbackScheme)
        guard let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems else {
            throw GoogleDriveBackupError.invalidResponse
        }
        if let errorParam = items.first(where: { $0.name == "error" })?.value {
            throw GoogleDriveBackupError.authFailed(errorParam)
        }
        let returnedState = items.first(where: { $0.name == "state" })?.value
        guard returnedState == state else {
            throw GoogleDriveBackupError.authFailed("State verification failed.")
        }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw GoogleDriveBackupError.authFailed("Missing authorization code.")
        }

        var tokens = try await apiClient.exchangeAuthorizationCode(
            code: code,
            codeVerifier: pkce.verifier,
            redirectURI: request.redirectURI,
            clientID: clientID
        )
        tokens.accountEmail = await apiClient.fetchAccountEmail(accessToken: tokens.accessToken)
        try tokenStore.save(tokens)

        isSignedIn = true
        accountEmail = tokens.accountEmail
        try? await refreshBackups()
    }

    func signOut() async {
        if let tokens = tokenStore.load() {
            let token = tokens.refreshToken ?? tokens.accessToken
            await apiClient.revokeToken(token)
        }
        tokenStore.clear()
        clearLocalSyncCaches()
        isSignedIn = false
        accountEmail = nil
        backups = []
        lastSummary = nil
        lastErrorMessage = nil
    }

    // MARK: - Backup, List, Restore, Delete

    @discardableResult
    func backUpNow(context: ModelContext) async throws -> GoogleDriveBackupSummary {
        guard !isBusy else { throw GoogleDriveBackupError.backupAlreadyRunning }
        isBusy = true
        lastErrorMessage = nil
        progressMessage = "Connecting to Google Drive…"
        defer {
            isBusy = false
            progressMessage = nil
        }

        do {
            let token = try await validAccessToken()
            let folders = try await ensureBackupFolders(accessToken: token)

            // 1. Export full library .zip snapshot
            progressMessage = "Exporting full library backup…"
            let stampFormatter = DateFormatter()
            stampFormatter.locale = Locale(identifier: "en_US_POSIX")
            stampFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let snapshotName = "NoteStudio-Backup-\(stampFormatter.string(from: Date())).zip"
            let tempZipURL = FileManager.default.temporaryDirectory.appendingPathComponent(snapshotName)
            defer { try? FileManager.default.removeItem(at: tempZipURL) }

            _ = try store.exportLibraryBackupZip(context: context, to: tempZipURL)

            progressMessage = "Uploading library snapshot…"
            _ = try await apiClient.uploadFileResumable(
                fileURL: tempZipURL,
                fileName: snapshotName,
                mimeType: "application/zip",
                parentID: folders.snapshotsID,
                appProperties: ["noteStudioKind": "libraryBackup"],
                accessToken: token
            )

            // Prune snapshots older than maxSnapshotCount
            var prunedCount = 0
            let allSnapshots = try await apiClient.listFiles(
                inFolderID: folders.snapshotsID,
                mimeType: "application/zip",
                accessToken: token
            )
            if allSnapshots.count > Self.maxSnapshotCount {
                for old in allSnapshots.dropFirst(Self.maxSnapshotCount) {
                    try? await apiClient.deleteFile(fileID: old.id, accessToken: token)
                    prunedCount += 1
                }
            }

            // 2. Sync readable PDFs organized by subject (incremental)
            var uploadedPDFs = 0
            var skippedPDFs = 0

            if settings.googleDriveIncludePDFs {
                let pdfResult = try await syncNotePDFs(
                    context: context,
                    notesFolderID: folders.notesID,
                    accessToken: token
                )
                uploadedPDFs = pdfResult.uploaded
                skippedPDFs = pdfResult.skipped
            }

            let refreshedSnapshots = Array(allSnapshots.prefix(Self.maxSnapshotCount))
            backups = refreshedSnapshots

            let completed = Date()
            settings.googleDriveLastBackupDate = completed
            let summary = GoogleDriveBackupSummary(
                snapshotFileName: snapshotName,
                uploadedPDFCount: uploadedPDFs,
                skippedPDFCount: skippedPDFs,
                prunedSnapshotCount: prunedCount,
                completedAt: completed
            )
            lastSummary = summary
            return summary
        } catch {
            handleError(error)
            throw error
        }
    }

    func refreshBackups() async throws {
        guard isSignedIn else {
            backups = []
            return
        }
        let token = try await validAccessToken()
        let folders = try await ensureBackupFolders(accessToken: token)
        backups = try await apiClient.listFiles(
            inFolderID: folders.snapshotsID,
            mimeType: "application/zip",
            accessToken: token
        )
    }

    @discardableResult
    func restoreBackup(_ item: GoogleDriveBackupItem, context: ModelContext) async throws -> Int {
        guard !isBusy else { throw GoogleDriveBackupError.backupAlreadyRunning }
        isBusy = true
        lastErrorMessage = nil
        progressMessage = "Downloading \(item.name)…"
        defer {
            isBusy = false
            progressMessage = nil
        }

        do {
            let token = try await validAccessToken()
            let tempZipURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("DriveRestore_\(UUID().uuidString).zip")
            defer { try? FileManager.default.removeItem(at: tempZipURL) }

            try await apiClient.downloadFile(fileID: item.id, to: tempZipURL, accessToken: token)
            progressMessage = "Restoring library…"
            return try store.restoreLibraryBackupZip(from: tempZipURL, context: context)
        } catch {
            handleError(error)
            throw error
        }
    }

    func deleteBackup(_ item: GoogleDriveBackupItem) async throws {
        guard !isBusy else { throw GoogleDriveBackupError.backupAlreadyRunning }
        let token = try await validAccessToken()
        try await apiClient.deleteFile(fileID: item.id, accessToken: token)
        backups.removeAll { $0.id == item.id }
    }

    // MARK: - Auto-Backup

    func shouldRunAutoBackup(now: Date = Date()) -> Bool {
        guard settings.googleDriveAutoBackupEnabled, isSignedIn, !isBusy else { return false }
        guard let last = settings.googleDriveLastBackupDate else { return true }
        return now.timeIntervalSince(last) >= settings.googleDriveBackupFrequency.intervalSeconds
    }

    func runAutoBackupIfNeeded(context: ModelContext) {
        guard shouldRunAutoBackup() else { return }
        endBackgroundTask()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "NoteStudioGoogleDriveBackup") { [weak self] in
            Task { @MainActor in
                self?.endBackgroundTask()
            }
        }
        Task { @MainActor in
            defer { self.endBackgroundTask() }
            _ = try? await backUpNow(context: context)
        }
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    // MARK: - Internal Helpers

    private func validAccessToken() async throws -> String {
        guard let current = tokenStore.load() else {
            isSignedIn = false
            accountEmail = nil
            throw GoogleDriveBackupError.notSignedIn
        }
        if !current.isExpired {
            return current.accessToken
        }
        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            tokenStore.clear()
            isSignedIn = false
            accountEmail = nil
            throw GoogleDriveBackupError.sessionExpired
        }
        let clientID = effectiveClientID
        guard !clientID.isEmpty else { throw GoogleDriveBackupError.missingClientID }

        do {
            let refreshed = try await apiClient.refreshAccessToken(
                refreshToken: refreshToken,
                clientID: clientID,
                existingEmail: current.accountEmail
            )
            try tokenStore.save(refreshed)
            accountEmail = refreshed.accountEmail
            return refreshed.accessToken
        } catch GoogleDriveBackupError.sessionExpired {
            tokenStore.clear()
            isSignedIn = false
            accountEmail = nil
            throw GoogleDriveBackupError.sessionExpired
        }
    }

    private func ensureBackupFolders(accessToken: String) async throws -> (rootID: String, snapshotsID: String, notesID: String) {
        let rootID = try await apiClient.findOrCreateFolder(
            name: Self.rootFolderName,
            parentID: nil,
            accessToken: accessToken
        )
        let snapshotsID = try await apiClient.findOrCreateFolder(
            name: Self.snapshotsFolderName,
            parentID: rootID,
            accessToken: accessToken
        )
        let notesID = try await apiClient.findOrCreateFolder(
            name: Self.notesFolderName,
            parentID: rootID,
            accessToken: accessToken
        )
        return (rootID, snapshotsID, notesID)
    }

    private func syncNotePDFs(
        context: ModelContext,
        notesFolderID: String,
        accessToken: String
    ) async throws -> (uploaded: Int, skipped: Int) {
        let allNotes = try context.fetch(FetchDescriptor<NoteDocument>())
        let activeNotes = allNotes.filter { !$0.isTrashed }
        guard !activeNotes.isEmpty else { return (0, 0) }

        let filenameInputs = activeNotes.map { note -> (id: UUID, title: String, subjectName: String) in
            let subjectName = GoogleDriveOAuthHelper.sanitizeDriveName(
                note.subject?.name ?? "",
                fallback: "Uncategorized"
            )
            return (note.id, note.title, subjectName)
        }
        let fileNamesByID = GoogleDriveOAuthHelper.resolveUniquePDFFilenames(for: filenameInputs)

        var syncRecords = loadSyncRecords()
        var subjectFolderCache: [String: String] = [:]
        var existingPDFsByFolder: [String: [String: String]] = [:]
        var uploaded = 0
        var skipped = 0

        for (idx, note) in activeNotes.enumerated() {
            let subjectName = GoogleDriveOAuthHelper.sanitizeDriveName(
                note.subject?.name ?? "",
                fallback: "Uncategorized"
            )
            let fileName = fileNamesByID[note.id] ?? "Untitled Note.pdf"

            if let existing = syncRecords[note.id],
               abs(note.updatedAt.timeIntervalSince(existing.updatedAt)) < 1.0,
               existing.subjectName == subjectName,
               existing.fileName == fileName {
                skipped += 1
                continue
            }

            progressMessage = "Syncing PDFs (\(idx + 1)/\(activeNotes.count)): \(note.title)"
            await Task.yield()

            let subjectFolderID: String
            if let cached = subjectFolderCache[subjectName] {
                subjectFolderID = cached
            } else {
                let resolved = try await apiClient.findOrCreateFolder(
                    name: subjectName,
                    parentID: notesFolderID,
                    accessToken: accessToken
                )
                subjectFolderCache[subjectName] = resolved
                subjectFolderID = resolved
            }

            let pdfData = try PDFService.exportFlattenedPDF(note: note, store: store)
            let tempPDF = FileManager.default.temporaryDirectory
                .appendingPathComponent("DrivePDF_\(note.id.uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: tempPDF) }
            try pdfData.write(to: tempPDF, options: .atomic)

            let previousRecord = syncRecords[note.id]
            var targetFileID = previousRecord?.driveFileID
            if targetFileID == nil {
                if existingPDFsByFolder[subjectFolderID] == nil {
                    let existing = (try? await apiClient.listFiles(
                        inFolderID: subjectFolderID,
                        mimeType: "application/pdf",
                        accessToken: accessToken
                    )) ?? []
                    existingPDFsByFolder[subjectFolderID] = Dictionary(
                        existing.map { ($0.name.lowercased(), $0.id) },
                        uniquingKeysWith: { first, _ in first }
                    )
                }
                targetFileID = existingPDFsByFolder[subjectFolderID]?[fileName.lowercased()]
            }

            let item: GoogleDriveBackupItem
            do {
                item = try await apiClient.uploadFileResumable(
                    fileURL: tempPDF,
                    fileName: fileName,
                    mimeType: "application/pdf",
                    parentID: subjectFolderID,
                    existingFileID: targetFileID,
                    previousParentID: previousRecord?.subjectFolderID,
                    appProperties: ["noteStudioNoteID": note.id.uuidString],
                    accessToken: accessToken
                )
            } catch GoogleDriveBackupError.apiError(let code, _) where code == 404 && targetFileID != nil {
                // User deleted the previous PDF in Google Drive — recreate cleanly
                item = try await apiClient.uploadFileResumable(
                    fileURL: tempPDF,
                    fileName: fileName,
                    mimeType: "application/pdf",
                    parentID: subjectFolderID,
                    appProperties: ["noteStudioNoteID": note.id.uuidString],
                    accessToken: accessToken
                )
            }

            syncRecords[note.id] = SyncedDriveNoteRecord(
                noteID: note.id,
                driveFileID: item.id,
                subjectFolderID: subjectFolderID,
                subjectName: subjectName,
                fileName: fileName,
                updatedAt: note.updatedAt
            )
            saveSyncRecords(syncRecords)
            uploaded += 1
        }

        return (uploaded, skipped)
    }

    private func runWebAuthSession(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: callbackScheme
            ) { [weak self] callbackURL, error in
                Task { @MainActor in
                    self?.activeAuthSession = nil
                    if let error {
                        if let authErr = error as? ASWebAuthenticationSessionError,
                           authErr.code == .canceledLogin {
                            continuation.resume(throwing: GoogleDriveBackupError.authCancelled)
                        } else {
                            continuation.resume(throwing: GoogleDriveBackupError.authFailed(error.localizedDescription))
                        }
                        return
                    }
                    guard let callbackURL else {
                        continuation.resume(throwing: GoogleDriveBackupError.invalidResponse)
                        return
                    }
                    continuation.resume(returning: callbackURL)
                }
            }
            session.presentationContextProvider = authPresenter
            session.prefersEphemeralWebBrowserSession = false
            activeAuthSession = session
            if !session.start() {
                activeAuthSession = nil
                continuation.resume(throwing: GoogleDriveBackupError.authFailed("Unable to open Google sign-in sheet."))
            }
        }
    }

    private func handleError(_ error: Error) {
        if case GoogleDriveBackupError.sessionExpired = error {
            tokenStore.clear()
            isSignedIn = false
            accountEmail = nil
        }
        lastErrorMessage = error.localizedDescription
    }

    private func loadSyncRecords() -> [UUID: SyncedDriveNoteRecord] {
        guard let data = defaults.data(forKey: syncRecordsKey),
              let list = try? JSONDecoder().decode([SyncedDriveNoteRecord].self, from: data) else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: list.map { ($0.noteID, $0) })
    }

    private func saveSyncRecords(_ records: [UUID: SyncedDriveNoteRecord]) {
        if let data = try? JSONEncoder().encode(Array(records.values)) {
            defaults.set(data, forKey: syncRecordsKey)
        }
    }

    private func clearLocalSyncCaches() {
        defaults.removeObject(forKey: syncRecordsKey)
    }
}
