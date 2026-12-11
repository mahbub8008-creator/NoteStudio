import CryptoKit
import Foundation
import SwiftData
import XCTest
@testable import NoteStudio

private final class InMemoryGoogleDriveTokenStore: GoogleDriveTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: GoogleDriveTokens?

    init(_ initial: GoogleDriveTokens? = nil) {
        self.stored = initial
    }

    func load() -> GoogleDriveTokens? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func save(_ tokens: GoogleDriveTokens) throws {
        lock.lock()
        defer { lock.unlock() }
        stored = tokens
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        stored = nil
    }
}

private final class FakeDriveState: @unchecked Sendable {
    struct Entry {
        var id: String
        var name: String
        var mimeType: String
        var parents: [String]
        var modifiedTime: String
        var seq: Int
        var data: Data
    }

    struct PendingUpload {
        var existingFileID: String?
        var name: String
        var mimeType: String
        var parents: [String]
        var addParent: String?
        var removeParent: String?
    }

    let lock = NSLock()
    var nextID = 1
    var nextSeq = 1
    var entries: [String: Entry] = [:]
    var pendingUploads: [String: PendingUpload] = [:]
    var refreshCallCount = 0
    var patchMoveCount = 0
    var deletedIDs: [String] = []

    func allocateID(prefix: String) -> String {
        let id = "\(prefix)_\(nextID)"
        nextID += 1
        return id
    }

    func allocateSeq() -> Int {
        let s = nextSeq
        nextSeq += 1
        return s
    }
}

private final class MockDriveURLProtocol: URLProtocol {
    static var state = FakeDriveState()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let bodyData = readRequestBody(request)
        let (status, headers, responseData) = handle(request: request, body: bodyData)
        let http = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.com")!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: responseData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private func readRequestBody(_ request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        return data
    }

    private func handle(request: URLRequest, body: Data) -> (Int, [String: String], Data) {
        let state = Self.state
        state.lock.lock()
        defer { state.lock.unlock() }

        guard let url = request.url else {
            return (400, [:], Data())
        }
        let method = request.httpMethod ?? "GET"
        let host = url.host ?? ""
        let path = url.path
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        // 1. OAuth token refresh
        if host == "oauth2.googleapis.com" && path == "/token" {
            state.refreshCallCount += 1
            let json = "{\"access_token\":\"fresh_access_token\",\"expires_in\":3600}"
            return (200, ["Content-Type": "application/json"], Data(json.utf8))
        }

        // 2. Resumable upload session PUT
        if host == "upload.mock.local" && method == "PUT" {
            let sessionID = String(path.dropFirst())
            guard let pending = state.pendingUploads.removeValue(forKey: sessionID) else {
                return (404, [:], Data())
            }
            let iso = ISO8601DateFormatter().string(from: Date())
            let fileID: String
            if let existingID = pending.existingFileID, var existing = state.entries[existingID] {
                existing.name = pending.name
                existing.data = body
                existing.modifiedTime = iso
                existing.seq = state.allocateSeq()
                if let removeP = pending.removeParent {
                    existing.parents.removeAll { $0 == removeP }
                }
                if let addP = pending.addParent, !existing.parents.contains(addP) {
                    existing.parents.append(addP)
                    state.patchMoveCount += 1
                }
                state.entries[existingID] = existing
                fileID = existingID
            } else {
                fileID = state.allocateID(prefix: "file")
                state.entries[fileID] = FakeDriveState.Entry(
                    id: fileID,
                    name: pending.name,
                    mimeType: pending.mimeType,
                    parents: pending.parents,
                    modifiedTime: iso,
                    seq: state.allocateSeq(),
                    data: body
                )
            }
            let entry = state.entries[fileID]!
            let respObj: [String: Any] = [
                "id": entry.id,
                "name": entry.name,
                "modifiedTime": entry.modifiedTime,
                "size": String(entry.data.count)
            ]
            let respData = (try? JSONSerialization.data(withJSONObject: respObj)) ?? Data()
            return (200, ["Content-Type": "application/json"], respData)
        }

        // 3. Resumable upload initiation (POST new / PATCH existing)
        if path.hasPrefix("/upload/drive/v3/files") && (method == "POST" || method == "PATCH") {
            let meta = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let name = meta["name"] as? String ?? "file"
            let parents = meta["parents"] as? [String] ?? []
            let mimeType = request.value(forHTTPHeaderField: "X-Upload-Content-Type") ?? "application/octet-stream"
            let existingID: String? = method == "PATCH" ? url.lastPathComponent : nil
            let addParent = queryItems.first(where: { $0.name == "addParents" })?.value
            let removeParent = queryItems.first(where: { $0.name == "removeParents" })?.value

            let sessionID = state.allocateID(prefix: "upload")
            state.pendingUploads[sessionID] = FakeDriveState.PendingUpload(
                existingFileID: existingID,
                name: name,
                mimeType: mimeType,
                parents: parents,
                addParent: addParent,
                removeParent: removeParent
            )
            return (200, ["Location": "https://upload.mock.local/\(sessionID)"], Data())
        }

        // 4. Drive v3 files endpoints
        if path == "/drive/v3/files" && method == "GET" {
            let q = queryItems.first(where: { $0.name == "q" })?.value ?? ""
            let matched = state.entries.values.filter { entry in
                matches(entry: entry, query: q)
            }.sorted { a, b in
                a.seq > b.seq
            }
            let filesArr: [[String: Any]] = matched.map { e in
                [
                    "id": e.id,
                    "name": e.name,
                    "modifiedTime": e.modifiedTime,
                    "size": String(e.data.count)
                ]
            }
            let respData = (try? JSONSerialization.data(withJSONObject: ["files": filesArr])) ?? Data()
            return (200, ["Content-Type": "application/json"], respData)
        }

        if path == "/drive/v3/files" && method == "POST" {
            let meta = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let name = meta["name"] as? String ?? "Folder"
            let mime = meta["mimeType"] as? String ?? "application/vnd.google-apps.folder"
            let parents = meta["parents"] as? [String] ?? ["root"]
            let id = state.allocateID(prefix: "folder")
            let iso = ISO8601DateFormatter().string(from: Date())
            state.entries[id] = FakeDriveState.Entry(
                id: id,
                name: name,
                mimeType: mime,
                parents: parents,
                modifiedTime: iso,
                seq: state.allocateSeq(),
                data: Data()
            )
            let respData = (try? JSONSerialization.data(withJSONObject: ["id": id, "name": name])) ?? Data()
            return (200, ["Content-Type": "application/json"], respData)
        }

        if path.hasPrefix("/drive/v3/files/") {
            let fileID = url.lastPathComponent
            if method == "GET" && queryItems.first(where: { $0.name == "alt" })?.value == "media" {
                guard let entry = state.entries[fileID] else { return (404, [:], Data()) }
                return (200, ["Content-Type": entry.mimeType], entry.data)
            }
            if method == "DELETE" {
                state.entries.removeValue(forKey: fileID)
                state.deletedIDs.append(fileID)
                return (204, [:], Data())
            }
        }

        return (404, [:], Data())
    }

    private func matches(entry: FakeDriveState.Entry, query: String) -> Bool {
        if let mimeRange = query.range(of: "mimeType='") {
            let rest = query[mimeRange.upperBound...]
            if let endQuote = rest.firstIndex(of: "'") {
                let expectedMime = String(rest[..<endQuote])
                if entry.mimeType != expectedMime { return false }
            }
        }
        if let nameRange = query.range(of: "name='") {
            let expectedName = extractEscapedDriveLiteral(from: query[nameRange.upperBound...])
            if entry.name != expectedName { return false }
        }
        if let inParentsRange = query.range(of: "' in parents") {
            let prefix = query[..<inParentsRange.lowerBound]
            if let openQuote = prefix.lastIndex(of: "'") {
                let expectedParent = String(prefix[prefix.index(after: openQuote)...])
                if !entry.parents.contains(expectedParent) { return false }
            }
        }
        return true
    }

    private func extractEscapedDriveLiteral(from slice: Substring) -> String {
        var result = ""
        var escaped = false
        for ch in slice {
            if escaped {
                result.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "'" {
                break
            } else {
                result.append(ch)
            }
        }
        return result
    }
}

final class GoogleDriveBackupTests: XCTestCase {
    private var tempRoot: URL!
    private var store: NoteFileStore!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("GoogleDriveTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        store = NoteFileStore(rootURL: tempRoot)
        MockDriveURLProtocol.state = FakeDriveState()
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testOAuthHelpersPKCEClientIDAndFilenameSanitization() throws {
        let validID = "  123456-abcDEF.apps.googleusercontent.com \n"
        XCTAssertEqual(
            GoogleDriveOAuthHelper.reversedClientID(from: validID),
            "com.googleusercontent.apps.123456-abcDEF"
        )
        XCTAssertNil(GoogleDriveOAuthHelper.reversedClientID(from: "not-a-google-id"))
        XCTAssertNil(GoogleDriveOAuthHelper.reversedClientID(from: ".apps.googleusercontent.com"))
        XCTAssertNil(GoogleDriveOAuthHelper.reversedClientID(from: "bad space.apps.googleusercontent.com"))

        let pkce = GoogleDriveOAuthHelper.generatePKCE()
        XCTAssertGreaterThanOrEqual(pkce.verifier.count, 43)
        XCTAssertFalse(pkce.verifier.contains("+"))
        XCTAssertFalse(pkce.verifier.contains("/"))
        XCTAssertFalse(pkce.verifier.contains("="))
        let expectedChallenge = GoogleDriveOAuthHelper.base64URLEncode(Data(SHA256.hash(data: Data(pkce.verifier.utf8))))
        XCTAssertEqual(pkce.challenge, expectedChallenge)

        let authReq = try XCTUnwrap(
            GoogleDriveOAuthHelper.authorizationRequest(clientID: validID, pkce: pkce, state: "state_123")
        )
        XCTAssertEqual(authReq.callbackScheme, "com.googleusercontent.apps.123456-abcDEF")
        XCTAssertEqual(authReq.redirectURI, "com.googleusercontent.apps.123456-abcDEF:/oauth2redirect")
        let authQuery = try XCTUnwrap(URLComponents(url: authReq.url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(authQuery.first(where: { $0.name == "code_challenge_method" })?.value, "S256")
        XCTAssertEqual(authQuery.first(where: { $0.name == "access_type" })?.value, "offline")
        XCTAssertEqual(authQuery.first(where: { $0.name == "state" })?.value, "state_123")
        XCTAssertTrue(authQuery.first(where: { $0.name == "scope" })?.value?.contains(GoogleDriveOAuthHelper.driveFileScope) == true)

        let encoded = String(
            data: GoogleDriveOAuthHelper.formEncode([("code", "4/0A+b=c&d e")]),
            encoding: .utf8
        )
        XCTAssertEqual(encoded, "code=4%2F0A%2Bb%3Dc%26d%20e")

        XCTAssertEqual(
            GoogleDriveOAuthHelper.escapeDriveQueryValue("O'Brien\\Notes"),
            "O\\'Brien\\\\Notes"
        )
        XCTAssertEqual(
            GoogleDriveOAuthHelper.sanitizeDriveName("  Lab 1 / Part: 2  ", fallback: "Untitled"),
            "Lab 1 Part 2"
        )
        XCTAssertEqual(GoogleDriveOAuthHelper.sanitizeDriveName("///", fallback: "Untitled"), "Untitled")

        let idA = UUID()
        let idB = UUID()
        let idC = UUID()
        let resolved = GoogleDriveOAuthHelper.resolveUniquePDFFilenames(for: [
            (id: idA, title: "Lecture", subjectName: "Physics"),
            (id: idB, title: "Lecture", subjectName: "Physics"),
            (id: idC, title: "Lecture", subjectName: "Math")
        ])
        XCTAssertNotEqual(resolved[idA], resolved[idB])
        XCTAssertTrue(resolved[idA]?.hasSuffix(".pdf") == true)
        XCTAssertTrue(resolved[idB]?.hasSuffix(".pdf") == true)
        XCTAssertEqual(resolved[idC], "Lecture.pdf")
    }

    func testGoogleDriveSettingsPersistence() throws {
        let suite = "NoteStudioTests.GDriveSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let s1 = AppSettings(defaults: defaults)
        XCTAssertTrue(s1.googleDriveIncludePDFs)
        XCTAssertFalse(s1.googleDriveAutoBackupEnabled)
        XCTAssertEqual(s1.googleDriveBackupFrequency, .daily)
        XCTAssertNil(s1.googleDriveLastBackupDate)

        let backupDate = Date(timeIntervalSince1970: 1_760_000_000)
        s1.googleDriveClientID = "999-test.apps.googleusercontent.com"
        s1.googleDriveAutoBackupEnabled = true
        s1.googleDriveBackupFrequency = .weekly
        s1.googleDriveIncludePDFs = false
        s1.googleDriveLastBackupDate = backupDate

        let s2 = AppSettings(defaults: defaults)
        XCTAssertEqual(s2.googleDriveClientID, "999-test.apps.googleusercontent.com")
        XCTAssertTrue(s2.googleDriveAutoBackupEnabled)
        XCTAssertEqual(s2.googleDriveBackupFrequency, .weekly)
        XCTAssertFalse(s2.googleDriveIncludePDFs)
        XCTAssertEqual(s2.googleDriveLastBackupDate?.timeIntervalSince1970 ?? 0, backupDate.timeIntervalSince1970, accuracy: 0.1)
    }

    @MainActor
    func testFullBackupIncrementalPDFSyncPruningAndRestoreRoundTrip() async throws {
        let suite = "NoteStudioTests.GDriveFlow.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.googleDriveClientID = "123456-test.apps.googleusercontent.com"
        settings.googleDriveIncludePDFs = true
        settings.googleDriveAutoBackupEnabled = true
        settings.googleDriveBackupFrequency = .daily

        // Start with an expired access token + refresh token to verify automatic refresh
        let tokenStore = InMemoryGoogleDriveTokenStore(
            GoogleDriveTokens(
                accessToken: "expired_token",
                refreshToken: "valid_refresh_token",
                expiresAt: Date().addingTimeInterval(-300),
                accountEmail: "student@example.com"
            )
        )

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockDriveURLProtocol.self]
        let mockSession = URLSession(configuration: sessionConfig)
        let apiClient = GoogleDriveAPIClient(session: mockSession)

        let manager = GoogleDriveBackupManager(
            settings: settings,
            tokenStore: tokenStore,
            apiClient: apiClient,
            store: store,
            defaults: defaults
        )
        XCTAssertTrue(manager.isSignedIn)
        XCTAssertEqual(manager.accountEmail, "student@example.com")
        XCTAssertTrue(manager.shouldRunAutoBackup())

        // Populate an in-memory library with 2 active notes (one in an apostrophe-named subject) + 1 trashed note
        let schema = Schema([NoteDivider.self, SubjectFolder.self, NoteTag.self, NoteDocument.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = container.mainContext

        let physics = SubjectFolder(name: "Physics", sortOrder: 0)
        let math = SubjectFolder(name: "O'Brien's Math", sortOrder: 1)
        let note1 = NoteDocument(title: "Kinematics", kind: .blank, subject: physics)
        let note2 = NoteDocument(title: "Integrals", kind: .blank, subject: math)
        let trashed = NoteDocument(title: "Old Scratch", kind: .blank, isTrashed: true, subject: physics)
        context.insert(physics)
        context.insert(math)
        context.insert(note1)
        context.insert(note2)
        context.insert(trashed)
        try context.save()

        try store.saveOverlays(
            PageOverlaysPayload(stickyNotes: [
                StickyNoteOverlay(frame: CodableRect(x: 20, y: 20, width: 120, height: 100), title: "Key", body: "v = u + at")
            ]),
            noteID: note1.id,
            pageID: note1.pages[0].id
        )

        // 1. First backup: refreshes token, uploads zip + 2 active PDFs (skips trashed)
        let summary1 = try await manager.backUpNow(context: context)
        XCTAssertEqual(MockDriveURLProtocol.state.refreshCallCount, 1)
        XCTAssertEqual(tokenStore.load()?.accessToken, "fresh_access_token")
        XCTAssertEqual(summary1.uploadedPDFCount, 2)
        XCTAssertEqual(summary1.skippedPDFCount, 0)
        XCTAssertEqual(manager.backups.count, 1)
        XCTAssertFalse(manager.shouldRunAutoBackup())

        // 2. Second backup with no changes: skips both unchanged PDFs
        let summary2 = try await manager.backUpNow(context: context)
        XCTAssertEqual(summary2.uploadedPDFCount, 0)
        XCTAssertEqual(summary2.skippedPDFCount, 2)
        XCTAssertEqual(manager.backups.count, 2)

        // 3. Edit and move note1 to another subject -> uploads only note1 and moves Drive parent
        note1.subject = math
        note1.updatedAt = note1.updatedAt.addingTimeInterval(60)
        try context.save()
        let summary3 = try await manager.backUpNow(context: context)
        XCTAssertEqual(summary3.uploadedPDFCount, 1)
        XCTAssertEqual(summary3.skippedPDFCount, 1)
        XCTAssertEqual(MockDriveURLProtocol.state.patchMoveCount, 1)

        // 4. Exceed maxSnapshotCount (5) -> older snapshots pruned cleanly
        _ = try await manager.backUpNow(context: context)
        _ = try await manager.backUpNow(context: context)
        let summary6 = try await manager.backUpNow(context: context)
        XCTAssertEqual(summary6.prunedSnapshotCount, 1)
        XCTAssertEqual(manager.backups.count, GoogleDriveBackupManager.maxSnapshotCount)
        XCTAssertFalse(MockDriveURLProtocol.state.deletedIDs.isEmpty)

        // 5. Restore latest Drive snapshot into a fresh container & fresh store
        let restoreRoot = tempRoot.appendingPathComponent("restored", isDirectory: true)
        let restoreStore = NoteFileStore(rootURL: restoreRoot)
        let restoreManager = GoogleDriveBackupManager(
            settings: settings,
            tokenStore: tokenStore,
            apiClient: apiClient,
            store: restoreStore,
            defaults: defaults
        )
        let container2 = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context2 = container2.mainContext

        let latestSnapshot = try XCTUnwrap(manager.backups.first)
        let restoredCount = try await restoreManager.restoreBackup(latestSnapshot, context: context2)
        XCTAssertEqual(restoredCount, 3)

        let restoredNotes = try context2.fetch(FetchDescriptor<NoteDocument>())
        let restoredKinematics = try XCTUnwrap(restoredNotes.first { $0.id == note1.id })
        XCTAssertEqual(restoredKinematics.title, "Kinematics")
        XCTAssertEqual(restoredKinematics.subject?.name, "O'Brien's Math")
        let restoredOverlays = restoreStore.loadOverlays(noteID: note1.id, pageID: note1.pages[0].id)
        XCTAssertEqual(restoredOverlays.stickyNotes.first?.body, "v = u + at")
    }
}
