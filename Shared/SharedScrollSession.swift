import Foundation

/// Shared App Group storage protocol used by both TalonShot and TalonShotBroadcastUpload.
nonisolated enum TalonShotSharedConfig {
    static let appGroupIdentifier = "group.com.dzg.apple.talon-shot.hx"
    static let broadcastExtensionBundleID = "com.dzg.apple.talon-shot.hx.BroadcastUpload"
    static let broadcastFinishedNotification = "com.dzg.apple.talon-shot.hx.broadcastFinished"
    static let sessionsFolderName = "ScrollSessions"
    static let manifestFileName = "manifest.json"
    static let maxFramesPerSession = 160
}

nonisolated struct ScrollBroadcastManifest: Codable, Equatable, Sendable, Identifiable {
    enum Status: String, Codable, Sendable {
        case recording
        case ready
        case failed
    }

    let id: String
    let startedAt: Date
    var finishedAt: Date?
    var status: Status
    var frameFilenames: [String]
    var pixelWidth: Int
    var pixelHeight: Int
    var note: String?
}

nonisolated struct SharedScrollSessionStore: Sendable {
    let baseDirectory: URL

    init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else if let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: TalonShotSharedConfig.appGroupIdentifier
        ) {
            self.baseDirectory = groupURL.appendingPathComponent(TalonShotSharedConfig.sessionsFolderName, isDirectory: true)
        } else {
            // Safe fallback for Simulator / environments where App Group provisioning is absent.
            self.baseDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent(TalonShotSharedConfig.sessionsFolderName, isDirectory: true)
        }
    }

    func sessionDirectory(id: String) -> URL {
        baseDirectory.appendingPathComponent(id, isDirectory: true)
    }

    func manifestURL(id: String) -> URL {
        sessionDirectory(id: id).appendingPathComponent(TalonShotSharedConfig.manifestFileName)
    }

    func createSession(id: String = UUID().uuidString, startedAt: Date = Date()) throws -> ScrollBroadcastManifest {
        let dir = sessionDirectory(id: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifest = ScrollBroadcastManifest(
            id: id,
            startedAt: startedAt,
            finishedAt: nil,
            status: .recording,
            frameFilenames: [],
            pixelWidth: 0,
            pixelHeight: 0,
            note: nil
        )
        try saveManifest(manifest)
        return manifest
    }

    func saveManifest(_ manifest: ScrollBroadcastManifest) throws {
        let dir = sessionDirectory(id: manifest.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        try data.write(to: manifestURL(id: manifest.id), options: .atomic)
    }

    func loadManifest(id: String) -> ScrollBroadcastManifest? {
        guard let data = try? Data(contentsOf: manifestURL(id: id)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ScrollBroadcastManifest.self, from: data)
    }

    func listSessions() -> [ScrollBroadcastManifest] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var manifests: [ScrollBroadcastManifest] = []
        for entry in entries {
            let file = entry.appendingPathComponent(TalonShotSharedConfig.manifestFileName)
            guard let data = try? Data(contentsOf: file),
                  let manifest = try? decoder.decode(ScrollBroadcastManifest.self, from: data) else {
                continue
            }
            manifests.append(manifest)
        }
        return manifests.sorted { ($0.finishedAt ?? $0.startedAt) > ($1.finishedAt ?? $1.startedAt) }
    }

    func latestReadySession() -> ScrollBroadcastManifest? {
        listSessions().first { $0.status == .ready && !$0.frameFilenames.isEmpty }
    }

    func frameURLs(for manifest: ScrollBroadcastManifest) -> [URL] {
        let dir = sessionDirectory(id: manifest.id)
        return manifest.frameFilenames
            .map { dir.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func deleteSession(id: String) {
        try? FileManager.default.removeItem(at: sessionDirectory(id: id))
    }

    func pruneOldSessions(keepingMostRecent limit: Int = 5) {
        let all = listSessions()
        guard all.count > limit else { return }
        for stale in all.dropFirst(limit) {
            deleteSession(id: stale.id)
        }
    }

    static func postBroadcastFinishedNotification() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let name = CFNotificationName(TalonShotSharedConfig.broadcastFinishedNotification as CFString)
        CFNotificationCenterPostNotification(center, name, nil, nil, true)
    }
}
