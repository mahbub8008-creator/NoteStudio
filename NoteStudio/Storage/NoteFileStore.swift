import Foundation
import PencilKit
import SwiftData
import UIKit

struct BackupDividerDTO: Codable {
    let id: UUID
    let name: String
    let sortOrder: Int
    let isExpanded: Bool
}

struct BackupSubjectDTO: Codable {
    let id: UUID
    let name: String
    let colorHex: String
    let iconName: String
    let sortOrder: Int
    let dividerID: UUID?
}

struct BackupTagDTO: Codable {
    let id: UUID
    let name: String
    let colorHex: String
}

struct BackupNoteDTO: Codable {
    let id: UUID
    let title: String
    let noteKindRaw: String
    let templateRaw: String
    let themeRaw: String
    let paperSizeRaw: String?
    let pagesJSON: String
    let isFavorite: Bool
    let isTrashed: Bool
    let trashedAt: Date?
    let createdAt: Date
    let updatedAt: Date
    let lastOpenedAt: Date
    let cachedPlainText: String
    let subjectID: UUID?
    let tagIDs: [UUID]
}

struct LibraryBackupManifest: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let dividers: [BackupDividerDTO]
    let subjects: [BackupSubjectDTO]
    let tags: [BackupTagDTO]
    let notes: [BackupNoteDTO]
}

struct SingleNotePackageManifest: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let note: BackupNoteDTO
}

struct NoteViewState: Codable, Equatable {
    var lastPageIndex: Int
    var lastPageID: UUID?
    var zoomScale: Double?
    var usesAutoScale: Bool?
    var viewportAnchorX: Double?
    var viewportAnchorY: Double?

    init(
        lastPageIndex: Int,
        lastPageID: UUID? = nil,
        zoomScale: Double? = nil,
        usesAutoScale: Bool? = nil,
        viewportAnchorX: Double? = nil,
        viewportAnchorY: Double? = nil
    ) {
        self.lastPageIndex = lastPageIndex
        self.lastPageID = lastPageID
        self.zoomScale = zoomScale
        self.usesAutoScale = usesAutoScale
        self.viewportAnchorX = viewportAnchorX
        self.viewportAnchorY = viewportAnchorY
    }
}

struct WorkspaceSessionState: Codable, Equatable {
    var openNoteIDs: [UUID]
    var primaryNoteID: UUID?
    var secondaryNoteID: UUID?
    var focusedPaneRaw: String
    var splitRatio: Double
}

final class NoteFileStore {
    static let shared = NoteFileStore()

    let rootURL: URL
    private let fm = FileManager.default
    private let viewStateLock = NSLock()
    private var viewStateCache: [UUID: NoteViewState] = [:]
    private let thumbnailCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 120
        return c
    }()
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static var defaultRootURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("NoteStudioData", isDirectory: true)
    }

    init(rootURL: URL = NoteFileStore.defaultRootURL) {
        self.rootURL = rootURL
        try? fm.createDirectory(at: notesRootURL, withIntermediateDirectories: true)
    }

    var notesRootURL: URL {
        rootURL.appendingPathComponent("Notes", isDirectory: true)
    }

    func noteDirectory(for noteID: UUID) -> URL {
        notesRootURL.appendingPathComponent(noteID.uuidString, isDirectory: true)
    }

    func pagesDirectory(for noteID: UUID) -> URL {
        noteDirectory(for: noteID).appendingPathComponent("pages", isDirectory: true)
    }

    func mediaDirectory(for noteID: UUID) -> URL {
        noteDirectory(for: noteID).appendingPathComponent("media", isDirectory: true)
    }

    func sourcePDFURL(for noteID: UUID) -> URL {
        noteDirectory(for: noteID).appendingPathComponent("source.pdf")
    }

    func drawingURL(noteID: UUID, pageID: UUID) -> URL {
        pagesDirectory(for: noteID).appendingPathComponent("\(pageID.uuidString).pkdrawing")
    }

    func inkURL(noteID: UUID, pageID: UUID) -> URL {
        pagesDirectory(for: noteID).appendingPathComponent("\(pageID.uuidString).ink.json")
    }

    func highlightsURL(noteID: UUID, pageID: UUID) -> URL {
        pagesDirectory(for: noteID).appendingPathComponent("\(pageID.uuidString).highlights.json")
    }

    func overlaysURL(noteID: UUID, pageID: UUID) -> URL {
        pagesDirectory(for: noteID).appendingPathComponent("\(pageID.uuidString).overlays.json")
    }

    func thumbnailURL(for noteID: UUID) -> URL {
        noteDirectory(for: noteID).appendingPathComponent("thumbnail.png")
    }

    func bookmarksURL(for noteID: UUID) -> URL {
        noteDirectory(for: noteID).appendingPathComponent("bookmarks.json")
    }

    func viewStateURL(for noteID: UUID) -> URL {
        noteDirectory(for: noteID).appendingPathComponent("view_state.json")
    }

    var workspaceSessionURL: URL {
        rootURL.appendingPathComponent("workspace_session.json")
    }

    func mediaURL(noteID: UUID, fileName: String) -> URL {
        mediaDirectory(for: noteID).appendingPathComponent(fileName)
    }

    func ensureNoteDirectories(for noteID: UUID) throws {
        try fm.createDirectory(at: pagesDirectory(for: noteID), withIntermediateDirectories: true)
        try fm.createDirectory(at: mediaDirectory(for: noteID), withIntermediateDirectories: true)
    }

    // MARK: - Drawings

    func loadDrawing(noteID: UUID, pageID: UUID) -> PKDrawing {
        let url = drawingURL(noteID: noteID, pageID: pageID)
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    func saveDrawing(_ drawing: PKDrawing, noteID: UUID, pageID: UUID) throws {
        try ensureNoteDirectories(for: noteID)
        let url = drawingURL(noteID: noteID, pageID: pageID)
        if drawing.strokes.isEmpty {
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
            }
            return
        }
        try drawing.dataRepresentation().write(to: url, options: .atomic)
    }

    // MARK: - Custom Pen Ink Strokes

    func loadInkStrokes(noteID: UUID, pageID: UUID) -> [PenStroke] {
        let url = inkURL(noteID: noteID, pageID: pageID)
        if fm.fileExists(atPath: url.path),
           let data = try? Data(contentsOf: url),
           let strokes = try? decoder.decode([PenStroke].self, from: data) {
            return strokes
        }
        // Seamless fallback migration for pages saved with legacy PencilKit .pkdrawing
        let legacyDrawing = loadDrawing(noteID: noteID, pageID: pageID)
        return PenStroke.fromLegacyPKDrawing(legacyDrawing)
    }

    func saveInkStrokes(_ strokes: [PenStroke], noteID: UUID, pageID: UUID) throws {
        try ensureNoteDirectories(for: noteID)
        let url = inkURL(noteID: noteID, pageID: pageID)
        let legacyURL = drawingURL(noteID: noteID, pageID: pageID)
        if fm.fileExists(atPath: legacyURL.path) {
            try? fm.removeItem(at: legacyURL)
        }
        if strokes.isEmpty {
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
            }
            return
        }
        let data = try encoder.encode(strokes)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Highlights

    func loadHighlights(noteID: UUID, pageID: UUID) -> [HighlightStroke] {
        let url = highlightsURL(noteID: noteID, pageID: pageID)
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let strokes = try? decoder.decode([HighlightStroke].self, from: data) else {
            return []
        }
        return strokes
    }

    func saveHighlights(_ strokes: [HighlightStroke], noteID: UUID, pageID: UUID) throws {
        try ensureNoteDirectories(for: noteID)
        let url = highlightsURL(noteID: noteID, pageID: pageID)
        if strokes.isEmpty {
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
            }
            return
        }
        let data = try encoder.encode(strokes)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Overlays

    func loadOverlays(noteID: UUID, pageID: UUID) -> PageOverlaysPayload {
        let url = overlaysURL(noteID: noteID, pageID: pageID)
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let payload = try? decoder.decode(PageOverlaysPayload.self, from: data) else {
            return PageOverlaysPayload()
        }
        return payload
    }

    func saveOverlays(_ payload: PageOverlaysPayload, noteID: UUID, pageID: UUID) throws {
        try ensureNoteDirectories(for: noteID)
        let url = overlaysURL(noteID: noteID, pageID: pageID)
        let data = try encoder.encode(payload)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Bookmarks

    func loadBookmarks(for noteID: UUID) -> [PageBookmark] {
        let url = bookmarksURL(for: noteID)
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let bookmarks = try? decoder.decode([PageBookmark].self, from: data) else {
            return []
        }
        return bookmarks
    }

    func saveBookmarks(_ bookmarks: [PageBookmark], for noteID: UUID) throws {
        try ensureNoteDirectories(for: noteID)
        let url = bookmarksURL(for: noteID)
        if bookmarks.isEmpty {
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
            }
            return
        }
        let data = try encoder.encode(bookmarks)
        try data.write(to: url, options: .atomic)
    }

    @discardableResult
    func toggleBookmark(
        noteID: UUID,
        pageID: UUID,
        defaultTitle: String,
        colorHex: String = "#F59E0B"
    ) throws -> [PageBookmark] {
        var current = loadBookmarks(for: noteID)
        if current.contains(where: { $0.pageID == pageID }) {
            current.removeAll { $0.pageID == pageID }
        } else {
            current.append(PageBookmark(pageID: pageID, title: defaultTitle, colorHex: colorHex))
        }
        try saveBookmarks(current, for: noteID)
        return current
    }

    @discardableResult
    func upsertBookmark(_ bookmark: PageBookmark, noteID: UUID) throws -> [PageBookmark] {
        var current = loadBookmarks(for: noteID)
        if let idx = current.firstIndex(where: { $0.id == bookmark.id }) {
            current[idx] = bookmark
        } else {
            current.append(bookmark)
        }
        try saveBookmarks(current, for: noteID)
        return current
    }

    @discardableResult
    func deleteBookmark(id: UUID, noteID: UUID) throws -> [PageBookmark] {
        var current = loadBookmarks(for: noteID)
        current.removeAll { $0.id == id }
        try saveBookmarks(current, for: noteID)
        return current
    }

    // MARK: - Page & Note Links

    func deleteLink(noteID: UUID, pageID: UUID, linkID: UUID) {
        var payload = loadOverlays(noteID: noteID, pageID: pageID)
        let beforeCount = payload.links.count
        payload.links.removeAll { $0.id == linkID }
        guard payload.links.count != beforeCount else { return }
        try? saveOverlays(payload, noteID: noteID, pageID: pageID)
    }

    /// Removes links that point at a deleted note, or at a deleted page of a note.
    func pruneLinks(targetNoteID: UUID, targetPageID: UUID? = nil) {
        guard let noteDirs = try? fm.contentsOfDirectory(at: notesRootURL, includingPropertiesForKeys: nil) else {
            return
        }
        for dir in noteDirs {
            guard let sourceNoteID = UUID(uuidString: dir.lastPathComponent) else { continue }
            let pagesDir = pagesDirectory(for: sourceNoteID)
            guard let files = try? fm.contentsOfDirectory(at: pagesDir, includingPropertiesForKeys: nil) else {
                continue
            }
            for file in files where file.lastPathComponent.hasSuffix(".overlays.json") {
                let idString = String(file.lastPathComponent.dropLast(".overlays.json".count))
                guard let pageID = UUID(uuidString: idString) else { continue }
                var payload = loadOverlays(noteID: sourceNoteID, pageID: pageID)
                let beforeCount = payload.links.count
                payload.links.removeAll { link in
                    guard link.targetNoteID == targetNoteID else { return false }
                    guard let targetPageID else { return true }
                    return link.targetPageID == targetPageID
                }
                if payload.links.count != beforeCount {
                    try? saveOverlays(payload, noteID: sourceNoteID, pageID: pageID)
                }
            }
        }
    }

    // MARK: - View State (Last Opened Page)

    func loadViewState(for noteID: UUID) -> NoteViewState? {
        viewStateLock.lock()
        if let cached = viewStateCache[noteID] {
            viewStateLock.unlock()
            return cached
        }
        viewStateLock.unlock()

        let url = viewStateURL(for: noteID)
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let state = try? decoder.decode(NoteViewState.self, from: data) else {
            return nil
        }

        viewStateLock.lock()
        viewStateCache[noteID] = state
        viewStateLock.unlock()
        return state
    }

    func loadLastPageIndex(for note: NoteDocument) -> Int {
        let pages = note.pages
        guard !pages.isEmpty else { return 0 }
        guard let state = loadViewState(for: note.id) else { return 0 }

        if let savedID = state.lastPageID {
            if pages.indices.contains(state.lastPageIndex),
               pages[state.lastPageIndex].id == savedID {
                return state.lastPageIndex
            }
            if let movedIndex = pages.firstIndex(where: { $0.id == savedID }) {
                return movedIndex
            }
        }
        return max(0, min(state.lastPageIndex, pages.count - 1))
    }

    func saveViewState(_ state: NoteViewState, for noteID: UUID) {
        var normalized = state
        normalized.lastPageIndex = max(0, state.lastPageIndex)

        viewStateLock.lock()
        if viewStateCache[noteID] == normalized {
            viewStateLock.unlock()
            return
        }
        viewStateCache[noteID] = normalized
        viewStateLock.unlock()

        try? ensureNoteDirectories(for: noteID)
        let url = viewStateURL(for: noteID)
        if let data = try? encoder.encode(normalized) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func saveLastPageIndex(_ pageIndex: Int, pageID: UUID?, for noteID: UUID) {
        let clamped = max(0, pageIndex)
        let existing = loadViewState(for: noteID)
        let samePage: Bool = {
            guard let existing else { return false }
            if let pageID, let existingID = existing.lastPageID {
                return pageID == existingID
            }
            return existing.lastPageIndex == clamped
        }()
        let state = NoteViewState(
            lastPageIndex: clamped,
            lastPageID: pageID,
            zoomScale: existing?.zoomScale,
            usesAutoScale: existing?.usesAutoScale,
            viewportAnchorX: samePage ? existing?.viewportAnchorX : nil,
            viewportAnchorY: samePage ? existing?.viewportAnchorY : nil
        )
        saveViewState(state, for: noteID)
    }

    func saveZoomScale(_ zoomScale: Double, for noteID: UUID, pageIndex: Int? = nil, pageID: UUID? = nil) {
        guard zoomScale.isFinite, zoomScale > 0 else { return }
        let existing = loadViewState(for: noteID)
        let state = NoteViewState(
            lastPageIndex: max(0, pageIndex ?? existing?.lastPageIndex ?? 0),
            lastPageID: pageID ?? existing?.lastPageID,
            zoomScale: zoomScale,
            usesAutoScale: false,
            viewportAnchorX: existing?.viewportAnchorX,
            viewportAnchorY: existing?.viewportAnchorY
        )
        saveViewState(state, for: noteID)
    }

    // MARK: - Workspace Session State (Last Opened Notes)

    func loadWorkspaceSession() -> WorkspaceSessionState? {
        let url = workspaceSessionURL
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let state = try? decoder.decode(WorkspaceSessionState.self, from: data) else {
            return nil
        }
        return state
    }

    func saveWorkspaceSession(_ state: WorkspaceSessionState) {
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        if let data = try? encoder.encode(state) {
            try? data.write(to: workspaceSessionURL, options: .atomic)
        }
    }

    func clearWorkspaceSession() {
        let url = workspaceSessionURL
        if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Media & Thumbnails

    @discardableResult
    func saveImageData(_ data: Data, noteID: UUID, preferredExtension: String = "png") throws -> String {
        try ensureNoteDirectories(for: noteID)
        let fileName = "\(UUID().uuidString).\(preferredExtension)"
        let url = mediaURL(noteID: noteID, fileName: fileName)
        try data.write(to: url, options: .atomic)
        return fileName
    }

    func loadImage(noteID: UUID, fileName: String) -> UIImage? {
        let url = mediaURL(noteID: noteID, fileName: fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func saveThumbnail(_ image: UIImage, noteID: UUID) throws {
        try ensureNoteDirectories(for: noteID)
        thumbnailCache.setObject(image, forKey: noteID.uuidString as NSString)
        if let data = image.pngData() {
            try data.write(to: thumbnailURL(for: noteID), options: .atomic)
        }
    }

    func loadThumbnail(noteID: UUID) -> UIImage? {
        let key = noteID.uuidString as NSString
        if let cached = thumbnailCache.object(forKey: key) {
            return cached
        }
        let url = thumbnailURL(for: noteID)
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let img = UIImage(data: data) else { return nil }
        thumbnailCache.setObject(img, forKey: key)
        return img
    }

    // MARK: - Page & Note Cleanup / Duplication

    func deletePageAssets(noteID: UUID, pageID: UUID) {
        try? fm.removeItem(at: inkURL(noteID: noteID, pageID: pageID))
        try? fm.removeItem(at: drawingURL(noteID: noteID, pageID: pageID))
        try? fm.removeItem(at: highlightsURL(noteID: noteID, pageID: pageID))
        try? fm.removeItem(at: overlaysURL(noteID: noteID, pageID: pageID))
        var bookmarks = loadBookmarks(for: noteID)
        let beforeCount = bookmarks.count
        bookmarks.removeAll { $0.pageID == pageID }
        if bookmarks.count != beforeCount {
            try? saveBookmarks(bookmarks, for: noteID)
        }
        pruneLinks(targetNoteID: noteID, targetPageID: pageID)
    }

    func duplicatePageAssets(noteID: UUID, sourcePageID: UUID, targetPageID: UUID) throws {
        try ensureNoteDirectories(for: noteID)
        let srcInk = inkURL(noteID: noteID, pageID: sourcePageID)
        if fm.fileExists(atPath: srcInk.path) {
            let sourceInk = loadInkStrokes(noteID: noteID, pageID: sourcePageID)
            let duplicatedInk = sourceInk.map { stroke in
                var copy = stroke
                copy.id = UUID()
                return copy
            }
            try saveInkStrokes(duplicatedInk, noteID: noteID, pageID: targetPageID)
        } else {
            let srcDrawing = drawingURL(noteID: noteID, pageID: sourcePageID)
            if fm.fileExists(atPath: srcDrawing.path) {
                try fm.copyItem(at: srcDrawing, to: drawingURL(noteID: noteID, pageID: targetPageID))
            }
        }
        let sourceHighlights = loadHighlights(noteID: noteID, pageID: sourcePageID)
        if !sourceHighlights.isEmpty {
            let duplicatedHighlights = sourceHighlights.map { stroke in
                var copy = stroke
                copy.id = UUID()
                return copy
            }
            try saveHighlights(duplicatedHighlights, noteID: noteID, pageID: targetPageID)
        }
        var payload = loadOverlays(noteID: noteID, pageID: sourcePageID)
        var textBoxIDMap: [UUID: UUID] = [:]
        payload.textBoxes = payload.textBoxes.map { box in
            var item = box
            let newID = UUID()
            textBoxIDMap[box.id] = newID
            item.id = newID
            return item
        }
        payload.stickyNotes = payload.stickyNotes.map { sticky in
            var item = sticky
            item.id = UUID()
            item.inkStrokes = item.inkStrokes.map { var s = $0; s.id = UUID(); return s }
            item.highlightStrokes = item.highlightStrokes.map { var h = $0; h.id = UUID(); return h }
            item.images = item.images.map { var img = $0; img.id = UUID(); return img }
            return item
        }
        payload.images = payload.images.map { var item = $0; item.id = UUID(); return item }
        payload.stickers = payload.stickers.map { var item = $0; item.id = UUID(); return item }
        payload.tapeStrips = payload.tapeStrips.map { var item = $0; item.id = UUID(); return item }
        payload.links = payload.links.map { link in
            var item = link
            item.id = UUID()
            item.pageID = targetPageID
            if let overlayID = link.overlayID, let mapped = textBoxIDMap[overlayID] {
                item.overlayID = mapped
            }
            return item
        }
        try saveOverlays(payload, noteID: noteID, pageID: targetPageID)
    }

    func duplicateNoteBundle(from sourceID: UUID, to targetID: UUID) throws {
        let srcDir = noteDirectory(for: sourceID)
        let dstDir = noteDirectory(for: targetID)
        if fm.fileExists(atPath: dstDir.path) {
            try fm.removeItem(at: dstDir)
        }
        if fm.fileExists(atPath: srcDir.path) {
            try fm.copyItem(at: srcDir, to: dstDir)
            let copiedViewState = viewStateURL(for: targetID)
            if fm.fileExists(atPath: copiedViewState.path) {
                try? fm.removeItem(at: copiedViewState)
            }
        } else {
            try ensureNoteDirectories(for: targetID)
        }
    }

    func deleteNoteBundle(noteID: UUID) {
        thumbnailCache.removeObject(forKey: noteID.uuidString as NSString)
        viewStateLock.lock()
        viewStateCache.removeValue(forKey: noteID)
        viewStateLock.unlock()
        let dir = noteDirectory(for: noteID)
        if fm.fileExists(atPath: dir.path) {
            try? fm.removeItem(at: dir)
        }
        pruneLinks(targetNoteID: noteID)
    }

    // MARK: - Full Library ZIP Backup & Restore

    @MainActor
    func exportLibraryBackupZip(context: ModelContext, to destinationZipURL: URL? = nil) throws -> URL {
        let dividers = try context.fetch(FetchDescriptor<NoteDivider>())
        let subjects = try context.fetch(FetchDescriptor<SubjectFolder>())
        let tags = try context.fetch(FetchDescriptor<NoteTag>())
        let notes = try context.fetch(FetchDescriptor<NoteDocument>())

        let manifest = LibraryBackupManifest(
            schemaVersion: 1,
            exportedAt: Date(),
            dividers: dividers.map {
                BackupDividerDTO(id: $0.id, name: $0.name, sortOrder: $0.sortOrder, isExpanded: $0.isExpanded)
            },
            subjects: subjects.map {
                BackupSubjectDTO(
                    id: $0.id,
                    name: $0.name,
                    colorHex: $0.colorHex,
                    iconName: $0.iconName,
                    sortOrder: $0.sortOrder,
                    dividerID: $0.divider?.id
                )
            },
            tags: tags.map {
                BackupTagDTO(id: $0.id, name: $0.name, colorHex: $0.colorHex)
            },
            notes: notes.map(dto(from:))
        )

        let stagingDir = fm.temporaryDirectory.appendingPathComponent("NoteStudioBackup_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: stagingDir.appendingPathComponent("library_manifest.json"), options: .atomic)

        if fm.fileExists(atPath: notesRootURL.path) {
            try fm.copyItem(at: notesRootURL, to: stagingDir.appendingPathComponent("Notes", isDirectory: true))
        }

        let targetURL = destinationZipURL ?? fm.temporaryDirectory.appendingPathComponent("NoteStudio-Backup.zip")
        try SimpleZipArchive.createZip(fromDirectory: stagingDir, to: targetURL)
        return targetURL
    }

    @MainActor
    func restoreLibraryBackupZip(from zipURL: URL, context: ModelContext) throws -> Int {
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("NoteStudioRestore_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }

        try SimpleZipArchive.extractZip(at: zipURL, to: stagingDir)
        let manifestURL = stagingDir.appendingPathComponent("library_manifest.json")
        let manifestData = try Data(contentsOf: manifestURL)
        let manifest = try decoder.decode(LibraryBackupManifest.self, from: manifestData)

        // Restore files under Notes/
        let extractedNotes = stagingDir.appendingPathComponent("Notes", isDirectory: true)
        if fm.fileExists(atPath: extractedNotes.path) {
            let noteDirs = try fm.contentsOfDirectory(at: extractedNotes, includingPropertiesForKeys: nil)
            for dir in noteDirs {
                let target = notesRootURL.appendingPathComponent(dir.lastPathComponent, isDirectory: true)
                if fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                }
                try fm.copyItem(at: dir, to: target)
            }
        }

        // Upsert Dividers
        var dividerByID: [UUID: NoteDivider] = Dictionary(
            uniqueKeysWithValues: (try context.fetch(FetchDescriptor<NoteDivider>())).map { ($0.id, $0) }
        )
        for dto in manifest.dividers {
            if let existing = dividerByID[dto.id] {
                existing.name = dto.name
                existing.sortOrder = dto.sortOrder
                existing.isExpanded = dto.isExpanded
            } else {
                let item = NoteDivider(id: dto.id, name: dto.name, sortOrder: dto.sortOrder, isExpanded: dto.isExpanded)
                context.insert(item)
                dividerByID[dto.id] = item
            }
        }

        // Upsert Subjects
        var subjectByID: [UUID: SubjectFolder] = Dictionary(
            uniqueKeysWithValues: (try context.fetch(FetchDescriptor<SubjectFolder>())).map { ($0.id, $0) }
        )
        for dto in manifest.subjects {
            let parentDivider = dto.dividerID.flatMap { dividerByID[$0] }
            if let existing = subjectByID[dto.id] {
                existing.name = dto.name
                existing.colorHex = dto.colorHex
                existing.iconName = dto.iconName
                existing.sortOrder = dto.sortOrder
                existing.divider = parentDivider
            } else {
                let item = SubjectFolder(
                    id: dto.id,
                    name: dto.name,
                    colorHex: dto.colorHex,
                    iconName: dto.iconName,
                    sortOrder: dto.sortOrder,
                    divider: parentDivider
                )
                context.insert(item)
                subjectByID[dto.id] = item
            }
        }

        // Upsert Tags
        var tagByID: [UUID: NoteTag] = Dictionary(
            uniqueKeysWithValues: (try context.fetch(FetchDescriptor<NoteTag>())).map { ($0.id, $0) }
        )
        for dto in manifest.tags {
            if let existing = tagByID[dto.id] {
                existing.name = dto.name
                existing.colorHex = dto.colorHex
            } else {
                let item = NoteTag(id: dto.id, name: dto.name, colorHex: dto.colorHex)
                context.insert(item)
                tagByID[dto.id] = item
            }
        }

        // Upsert Notes
        let existingNotes = Dictionary(
            uniqueKeysWithValues: (try context.fetch(FetchDescriptor<NoteDocument>())).map { ($0.id, $0) }
        )
        var restoredCount = 0
        for dto in manifest.notes {
            let targetSubject = dto.subjectID.flatMap { subjectByID[$0] }
            let targetTags = dto.tagIDs.compactMap { tagByID[$0] }
            if let existing = existingNotes[dto.id] {
                apply(dto: dto, to: existing, subject: targetSubject, tags: targetTags)
            } else {
                let note = NoteDocument(id: dto.id, title: dto.title)
                apply(dto: dto, to: note, subject: targetSubject, tags: targetTags)
                context.insert(note)
            }
            restoredCount += 1
        }

        try context.save()
        return restoredCount
    }

    // MARK: - Single Note (.notestudio) Package Export & Import

    @MainActor
    func exportNotePackage(_ note: NoteDocument, to destinationURL: URL? = nil) throws -> URL {
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("NotePkg_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let manifest = SingleNotePackageManifest(
            schemaVersion: 1,
            exportedAt: Date(),
            note: dto(from: note)
        )
        try encoder.encode(manifest).write(to: stagingDir.appendingPathComponent("note_manifest.json"), options: .atomic)

        let noteDir = noteDirectory(for: note.id)
        if fm.fileExists(atPath: noteDir.path) {
            try fm.copyItem(at: noteDir, to: stagingDir.appendingPathComponent("bundle", isDirectory: true))
        }

        let safeTitle = note.title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = (safeTitle.isEmpty ? "Note" : safeTitle) + ".notestudio"
        let outURL = destinationURL ?? fm.temporaryDirectory.appendingPathComponent(fileName)
        try SimpleZipArchive.createZip(fromDirectory: stagingDir, to: outURL)
        return outURL
    }

    @MainActor
    func importNotePackage(from packageURL: URL, into subject: SubjectFolder?, context: ModelContext) throws -> NoteDocument {
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("NoteImport_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }
        try SimpleZipArchive.extractZip(at: packageURL, to: stagingDir)

        let manifestData = try Data(contentsOf: stagingDir.appendingPathComponent("note_manifest.json"))
        let manifest = try decoder.decode(SingleNotePackageManifest.self, from: manifestData)

        let newID = UUID()
        let srcBundle = stagingDir.appendingPathComponent("bundle", isDirectory: true)
        let dstBundle = noteDirectory(for: newID)
        if fm.fileExists(atPath: srcBundle.path) {
            try fm.copyItem(at: srcBundle, to: dstBundle)
        } else {
            try ensureNoteDirectories(for: newID)
        }

        let imported = NoteDocument(
            id: newID,
            title: manifest.note.title,
            kind: NoteKind(rawValue: manifest.note.noteKindRaw) ?? .blank,
            template: PaperTemplate(rawValue: manifest.note.templateRaw) ?? .ruledNarrow,
            theme: PaperTheme(rawValue: manifest.note.themeRaw) ?? .white,
            paperSize: PaperSize(rawValue: manifest.note.paperSizeRaw ?? "") ?? .letter,
            isFavorite: manifest.note.isFavorite,
            isTrashed: false,
            createdAt: Date(),
            updatedAt: Date(),
            lastOpenedAt: Date(),
            cachedPlainText: manifest.note.cachedPlainText,
            subject: subject
        )
        imported.pagesJSON = manifest.note.pagesJSON
        context.insert(imported)
        try context.save()
        return imported
    }

    // MARK: - Helpers

    private func dto(from note: NoteDocument) -> BackupNoteDTO {
        BackupNoteDTO(
            id: note.id,
            title: note.title,
            noteKindRaw: note.noteKindRaw,
            templateRaw: note.templateRaw,
            themeRaw: note.themeRaw,
            paperSizeRaw: note.paperSizeRaw,
            pagesJSON: note.pagesJSON,
            isFavorite: note.isFavorite,
            isTrashed: note.isTrashed,
            trashedAt: note.trashedAt,
            createdAt: note.createdAt,
            updatedAt: note.updatedAt,
            lastOpenedAt: note.lastOpenedAt,
            cachedPlainText: note.cachedPlainText,
            subjectID: note.subject?.id,
            tagIDs: note.tags.map(\.id)
        )
    }

    private func apply(dto: BackupNoteDTO, to note: NoteDocument, subject: SubjectFolder?, tags: [NoteTag]) {
        note.title = dto.title
        note.noteKindRaw = dto.noteKindRaw
        note.templateRaw = dto.templateRaw
        note.themeRaw = dto.themeRaw
        note.paperSizeRaw = dto.paperSizeRaw ?? PaperSize.letter.rawValue
        note.pagesJSON = dto.pagesJSON
        note.isFavorite = dto.isFavorite
        note.isTrashed = dto.isTrashed
        note.trashedAt = dto.trashedAt
        note.createdAt = dto.createdAt
        note.updatedAt = dto.updatedAt
        note.lastOpenedAt = dto.lastOpenedAt
        note.cachedPlainText = dto.cachedPlainText
        note.subject = subject
        note.tags = tags
    }
}
