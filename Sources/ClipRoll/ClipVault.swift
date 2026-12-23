import CryptoKit
import Foundation
import Security

// One local record per clip avoids rewriting every image on each copy.
// Only an explicit import can ask for the previous archive's Keychain item.
final class ClipVault: @unchecked Sendable {
    enum Failure: Error { case invalidRecord, unavailable }
    private struct Record: Codable, Equatable {
        let content: Data
        let image: Bool
        let filename: String?
        let recognizedText: String?
        let source: ClipSource?
        let date: Date
        let pinned: Bool

        init(_ clip: Clip) {
            switch clip.content {
            case .text(let text): content = Data(text.utf8); filename = nil
            case .image(let picture): content = picture.png; filename = picture.filename
            }
            image = clip.isImage
            recognizedText = clip.recognitionFailed ? nil : clip.recognizedText
            source = clip.source
            date = clip.date
            pinned = clip.pinned
        }

        func clip() throws -> Clip {
            var item: Clip
            if image { item = try Clip(image: Picture(data: content, filename: filename)) }
            else if let text = String(data: content, encoding: .utf8) { item = Clip(text: text) }
            else { throw Failure.invalidRecord }
            item.date = date
            item.pinned = pinned
            item.source = source
            item.recognizedText = recognizedText
            return item
        }
    }

    private struct Stamp: Equatable {
        let date: Date
        let pinned: Bool
        let source: ClipSource?
        let title: String
        let recognizedText: String?
        init(_ clip: Clip) {
            recognizedText = clip.recognitionFailed ? nil : clip.recognizedText
            date = clip.date; pinned = clip.pinned; source = clip.source; title = clip.title
        }
    }

    private let folder: URL
    private let legacyFolder: URL?
    private let legacyKey: @Sendable () throws -> SymmetricKey
    private var importMarker: URL { folder.appending(path: ".imported-v1") }
    // All mutable storage below is confined to io. Drain it before process termination.
    private let io = DispatchQueue(label: "ClipRoll.local-history", qos: .utility)
    private var written: [Clip.ID: Stamp] = [:]
    private var failedToLoad = false
    private var latest: [Clip]?
    private let lock = NSLock()

    init(folder: URL, legacyFolder: URL? = nil,
         legacyKey: @escaping @Sendable () throws -> SymmetricKey = ClipVault.previousKey) {
        self.folder = folder
        self.legacyFolder = legacyFolder
        self.legacyKey = legacyKey
    }

    static func local() -> ClipVault {
        let root = URL.applicationSupportDirectory.appending(path: "ClipRoll")
        return ClipVault(folder: root.appending(path: "History-v2"), legacyFolder: root.appending(path: "History-v1"))
    }

    private static func previousKey() throws -> SymmetricKey {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "local.cliproll.ClipboardManager.history.v1",
                                    kSecAttrAccount as String: "ClipRoll local archive",
                                    kSecReturnData as String: true]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let bytes = result as? Data, bytes.count == 32 else { throw Failure.unavailable }
        return SymmetricKey(data: bytes)
    }

    private func files(in directory: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw Failure.invalidRecord
        }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
            .filter { $0.pathExtension == "clip" }
    }

    var hasPreviousHistory: Bool {
        guard let legacyFolder, !FileManager.default.fileExists(atPath: importMarker.path) else { return false }
        return (try? files(in: legacyFolder).isEmpty) == false
    }

    // Run outside the live archive queue. Even if the user leaves a macOS dialog
    // open, new copies must keep saving and shutdown must still be able to flush.
    func readPreviousHistory() throws -> [Clip] {
        guard let legacyFolder, !FileManager.default.fileExists(atPath: importMarker.path) else { throw Failure.unavailable }
        let urls = try files(in: legacyFolder)
        guard !urls.isEmpty else { throw Failure.unavailable }
        let key = try legacyKey()
        return try urls.map { url in
            try autoreleasepool {
                let box = try AES.GCM.SealedBox(combined: recordBytes(url))
                let plain = try AES.GCM.open(box, using: key)
                let clip = try PropertyListDecoder().decode(Record.self, from: plain).clip()
                let tag = HMAC<SHA256>.authenticationCode(for: Data(clip.id), using: key)
                let name = Data(tag).base64EncodedString().replacingOccurrences(of: "/", with: "_")
                guard url.lastPathComponent == name + ".clip" else { throw Failure.invalidRecord }
                return clip
            }
        }
    }

    func finishImport(_ clips: [Clip]) throws {
        try verifySaved(clips)
        try Data().write(to: importMarker, options: .atomic)
    }

    private func file(for id: Clip.ID) -> URL {
        folder.appendingPathComponent(Data(id).base64EncodedString().replacingOccurrences(of: "/", with: "_") + ".clip")
    }

    private func recordBytes(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size <= Picture.byteLimit + 196_608 else { throw Failure.invalidRecord }
        return try Data(contentsOf: url)
    }

    private func read(_ url: URL) throws -> Record {
        let bytes = try recordBytes(url)
        let payload = bytes.dropLast(SHA256.Digest.byteCount)
        guard bytes.suffix(SHA256.Digest.byteCount).elementsEqual(SHA256.hash(data: payload)) else { throw Failure.invalidRecord }
        return try PropertyListDecoder().decode(Record.self, from: payload)
    }

    // Drain outstanding writes and compare each disk record to the running session.
    func verifySaved(_ clips: [Clip]) throws {
        try io.sync {
            guard !failedToLoad, written.count == clips.count else { throw Failure.unavailable }
            guard try files(in: folder).count == clips.count else { throw Failure.invalidRecord }
            for clip in clips {
                try autoreleasepool {
                    let saved = try read(file(for: clip.id))
                    guard saved == Record(clip) else { throw Failure.invalidRecord }
                }
            }
        }
    }

    func load() throws -> [Clip] {
        try io.sync {
            do {
                var restored: [Clip] = []
                for url in try files(in: folder) {
                    let clip = try autoreleasepool { try read(url).clip() }
                    guard file(for: clip.id).lastPathComponent == url.lastPathComponent else { throw Failure.invalidRecord }
                    written[clip.id] = Stamp(clip)
                    restored.append(clip)
                }
                return restored.sorted { $0.date > $1.date }
            } catch {
                failedToLoad = true // Never replace unreadable pins with an empty session.
                throw error
            }
        }
    }

    func prepare() throws {
        try io.sync {
            guard !failedToLoad else { throw Failure.unavailable }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw Failure.unavailable }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            var location = folder
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try location.setResourceValues(flags)
        }
    }

    func save(_ clips: [Clip], onError: @escaping @MainActor @Sendable () -> Void) {
        // Coalesce snapshots during bursts so evicted images don't accumulate on the queue.
        lock.withLock { latest = clips }
        io.async { [self] in
            guard let snapshot = lock.withLock({ let value = latest; latest = nil; return value }) else { return }
            do { try write(snapshot) }
            catch { Task { @MainActor in onError() } }
        }
    }

    private func write(_ clips: [Clip]) throws {
        guard !failedToLoad, !clips.isEmpty || !written.isEmpty else { return }
        let keep = Set(clips.map(\.id))
        for id in written.keys where !keep.contains(id) {
            let url = file(for: id)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            written.removeValue(forKey: id)
        }
        for clip in clips where written[clip.id] != Stamp(clip) {
            try autoreleasepool {
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                var bytes = try encoder.encode(Record(clip))
                // The checksum detects corruption; it is not encryption.
                let checksum = SHA256.hash(data: bytes)
                bytes.append(contentsOf: checksum)
                let url = file(for: clip.id)
                try bytes.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                written[clip.id] = Stamp(clip)
            }
        }
    }

    func flush() { io.sync {} }
}
