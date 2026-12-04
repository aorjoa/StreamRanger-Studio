import Foundation

public struct StudioWorkspaceDocument: Codable, Sendable {
    public var schemaVersion: Int
    public var workspace: WorkspaceSummary
    public var studios: [Studio]
    public var activeStudioID: UUID?

    public init(
        schemaVersion: Int = 1,
        workspace: WorkspaceSummary = WorkspaceSummary(name: "Personal Studio"),
        studios: [Studio] = [],
        activeStudioID: UUID? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.workspace = workspace
        self.studios = studios
        self.activeStudioID = activeStudioID
    }
}

public actor StudioRepository {
    private let storageURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directoryURL: URL? = nil) {
        let baseDir: URL
        if let directoryURL {
            baseDir = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            baseDir = appSupport.appendingPathComponent("StreamRanger", isDirectory: true)
        }
        self.storageURL = baseDir.appendingPathComponent("studios.json")

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func loadOrCreateDefault() throws -> StudioWorkspaceDocument {
        if FileManager.default.fileExists(atPath: storageURL.path) {
            let data = try Data(contentsOf: storageURL)
            var doc = try decoder.decode(StudioWorkspaceDocument.self, from: data)
            if !doc.studios.isEmpty {
                var migrated = false
                for sIdx in doc.studios.indices {
                    for dIdx in doc.studios[sIdx].destinations.indices {
                        let url = doc.studios[sIdx].destinations[dIdx].rtmpURL
                        if url.contains("rtmps://a.rtmp.youtube.com") {
                            doc.studios[sIdx].destinations[dIdx].rtmpURL = url.replacingOccurrences(
                                of: "rtmps://a.rtmp.youtube.com",
                                with: "rtmps://a.rtmps.youtube.com"
                            )
                            migrated = true
                        }
                        if url == "rtmp://127.0.0.1:1935/live" && doc.studios[sIdx].destinations[dIdx].name == "Local RTMP Test" && doc.studios[sIdx].destinations[dIdx].isEnabledForGoLive {
                            doc.studios[sIdx].destinations[dIdx].isEnabledForGoLive = false
                            migrated = true
                        }
                    }
                    let existingSynths = Set(doc.studios[sIdx].soundboard.compactMap(\.builtInSynth))
                    for defaultItem in SoundEffectItem.builtInDefaults {
                        if let synth = defaultItem.builtInSynth, !existingSynths.contains(synth) {
                            doc.studios[sIdx].soundboard.append(defaultItem)
                            migrated = true
                        }
                    }
                }
                if migrated {
                    try? save(doc)
                }
                return doc
            }
        }

        let starter = Self.makeStarterDocument()
        try save(starter)
        return starter
    }

    public func save(_ document: StudioWorkspaceDocument) throws {
        let dir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try encoder.encode(document)
        try data.write(to: storageURL, options: [.atomic])
    }

    public static func makeStarterDocument() -> StudioWorkspaceDocument {
        let openingScene = StudioScene(
            name: "Intro & Welcome",
            layout: .solo,
            showLogo: true,
            backgroundColorHex: "#101423"
        )
        let interviewScene = StudioScene(
            name: "Host + Guest Split",
            layout: .sideBySide,
            showLogo: true,
            backgroundColorHex: "#14182B"
        )
        let panelScene = StudioScene(
            name: "Panel Grid (Up to 10)",
            layout: .grid,
            showLogo: true,
            backgroundColorHex: "#0E121F"
        )
        let demoScene = StudioScene(
            name: "Live Screen Demo",
            layout: .screenWithHost,
            showLogo: true,
            backgroundColorHex: "#111827"
        )

        let folders = [
            SceneFolder(name: "Show Openers", iconName: "sparkles.tv", scenes: [openingScene]),
            SceneFolder(name: "Interviews & Panels", iconName: "person.3.fill", scenes: [interviewScene, panelScene]),
            SceneFolder(name: "Product Demos", iconName: "macwindow", scenes: [demoScene])
        ]

        let destinations = [
            StreamDestination(name: "YouTube Main", platform: .youtube, isEnabledForGoLive: true),
            StreamDestination(name: "LinkedIn Live", platform: .linkedin, isEnabledForGoLive: false),
            StreamDestination(name: "Kick Channel", platform: .kick, isEnabledForGoLive: false),
            StreamDestination(name: "Local RTMP Test", platform: .customRTMP, rtmpURL: "rtmp://127.0.0.1:1935/live", isEnabledForGoLive: false)
        ]

        let studio = Studio(
            name: "Main Live Show",
            orientation: .landscape,
            resolution: .hd1080,
            sceneFolders: folders,
            activeSceneID: openingScene.id,
            branding: .default,
            destinations: destinations,
            teleprompterScript: .default,
            studioNotes: [
                StudioNote(
                    title: "Pre-Flight Checklist",
                    content: "- Check mic level & Podcast Warmth FX\n- Confirm 16:9 or 9:16 orientation\n- Test Soundboard hotkeys (1-8)\n- Drop QR code link before Q&A"
                )
            ]
        )

        let verticalStudio = Studio(
            name: "Vertical Shorts Live (9:16)",
            orientation: .portrait,
            resolution: .hd1080,
            sceneFolders: [
                SceneFolder(name: "Vertical Scenes", iconName: "iphone", scenes: [
                    StudioScene(name: "Solo Vertical", layout: .solo),
                    StudioScene(name: "Top/Bottom Co-Host", layout: .sideBySide)
                ])
            ],
            branding: .default,
            destinations: [
                StreamDestination(name: "YouTube Shorts Live", platform: .youtube, isEnabledForGoLive: true)
            ]
        )

        return StudioWorkspaceDocument(
            workspace: WorkspaceSummary(name: "StreamRanger Studio", seatRole: .owner),
            studios: [studio, verticalStudio],
            activeStudioID: studio.id
        )
    }
}
