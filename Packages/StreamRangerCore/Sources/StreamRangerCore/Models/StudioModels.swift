import CoreGraphics
import Foundation

// MARK: - Orientation & Resolution

public enum CanvasOrientation: String, Codable, Sendable, CaseIterable, Identifiable {
    case landscape
    case portrait

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .landscape: return "Landscape (16:9)"
        case .portrait: return "Portrait (9:16)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .landscape: return "16:9"
        case .portrait: return "9:16"
        }
    }

    public var aspectRatio: CGFloat {
        switch self {
        case .landscape: return 16.0 / 9.0
        case .portrait: return 9.0 / 16.0
        }
    }

    public func pixelSize(for quality: ResolutionTier) -> CGSize {
        switch (self, quality) {
        case (.landscape, .hd1080): return CGSize(width: 1920, height: 1080)
        case (.landscape, .uhd4k): return CGSize(width: 3840, height: 2160)
        case (.portrait, .hd1080): return CGSize(width: 1080, height: 1920)
        case (.portrait, .uhd4k): return CGSize(width: 2160, height: 3840)
        }
    }
}

public enum ResolutionTier: String, Codable, Sendable, CaseIterable, Identifiable {
    case hd1080
    case uhd4k

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hd1080: return "1080p HD"
        case .uhd4k: return "4K UHD"
        }
    }
}

// MARK: - Normalized Geometry

public struct NormalizedRect: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public func pixelRect(in canvasSize: CGSize) -> CGRect {
        CGRect(
            x: x * canvasSize.width,
            y: y * canvasSize.height,
            width: width * canvasSize.width,
            height: height * canvasSize.height
        )
    }

    public func intersects(_ other: NormalizedRect, tolerance: Double = 1e-6) -> Bool {
        let overlapX = min(maxX, other.maxX) - max(minX, other.minX)
        let overlapY = min(maxY, other.maxY) - max(minY, other.minY)
        return overlapX > tolerance && overlapY > tolerance
    }
}

public enum LayoutTemplate: String, Codable, Sendable, CaseIterable, Identifiable {
    case solo
    case sideBySide
    case grid
    case pictureInPicture
    case screenWithHost
    case screenWithStrip
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .solo: return "Solo"
        case .sideBySide: return "Split"
        case .grid: return "Grid"
        case .pictureInPicture: return "PiP"
        case .screenWithHost: return "Screen + Host"
        case .screenWithStrip: return "Screen + Strip"
        case .custom: return "Custom"
        }
    }

    public var symbolName: String {
        switch self {
        case .solo: return "rectangle.inset.filled"
        case .sideBySide: return "rectangle.split.2x1"
        case .grid: return "square.grid.2x2"
        case .pictureInPicture: return "pip.fill"
        case .screenWithHost: return "rectangle.inset.bottomright.filled"
        case .screenWithStrip: return "rectangle.split.3x1"
        case .custom: return "slider.horizontal.below.rectangle"
        }
    }
}

// MARK: - Studio, Scene Folders & Scenes

public struct Studio: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var orientation: CanvasOrientation
    public var resolution: ResolutionTier
    public var sceneFolders: [SceneFolder]
    public var activeSceneID: UUID?
    public var branding: BrandingKit
    public var destinations: [StreamDestination]
    public var teleprompterScript: TeleprompterScript
    public var studioNotes: [StudioNote]
    public var soundboard: [SoundEffectItem]
    public var scheduledStreams: [ScheduledStreamItem]
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        orientation: CanvasOrientation = .landscape,
        resolution: ResolutionTier = .hd1080,
        sceneFolders: [SceneFolder] = [],
        activeSceneID: UUID? = nil,
        branding: BrandingKit = .default,
        destinations: [StreamDestination] = [],
        teleprompterScript: TeleprompterScript = .default,
        studioNotes: [StudioNote] = [],
        soundboard: [SoundEffectItem] = SoundEffectItem.builtInDefaults,
        scheduledStreams: [ScheduledStreamItem] = [],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.orientation = orientation
        self.resolution = resolution
        self.sceneFolders = sceneFolders
        self.activeSceneID = activeSceneID
        self.branding = branding
        self.destinations = destinations
        self.teleprompterScript = teleprompterScript
        self.studioNotes = studioNotes
        self.soundboard = soundboard
        self.scheduledStreams = scheduledStreams
        self.updatedAt = updatedAt
    }

    public var allScenes: [StudioScene] {
        sceneFolders.flatMap(\.scenes)
    }

    public var activeScene: StudioScene? {
        if let activeSceneID {
            return allScenes.first { $0.id == activeSceneID }
        }
        return allScenes.first
    }
}

public struct SceneFolder: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var iconName: String
    public var isExpanded: Bool
    public var scenes: [StudioScene]

    public init(
        id: UUID = UUID(),
        name: String,
        iconName: String = "folder.fill",
        isExpanded: Bool = true,
        scenes: [StudioScene] = []
    ) {
        self.id = id
        self.name = name
        self.iconName = iconName
        self.isExpanded = isExpanded
        self.scenes = scenes
    }
}

public struct StudioScene: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var layout: LayoutTemplate
    public var customSlots: [NormalizedRect]
    public var showLogo: Bool
    public var activeBannerID: UUID?
    public var activeOverlayID: UUID?
    public var backgroundColorHex: String
    public var activeVirtualBackgroundID: UUID?

    public init(
        id: UUID = UUID(),
        name: String,
        layout: LayoutTemplate = .solo,
        customSlots: [NormalizedRect] = [],
        showLogo: Bool = true,
        activeBannerID: UUID? = nil,
        activeOverlayID: UUID? = nil,
        backgroundColorHex: String = "#111522",
        activeVirtualBackgroundID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.layout = layout
        self.customSlots = customSlots
        self.showLogo = showLogo
        self.activeBannerID = activeBannerID
        self.activeOverlayID = activeOverlayID
        self.backgroundColorHex = backgroundColorHex
        self.activeVirtualBackgroundID = activeVirtualBackgroundID
    }
}

// MARK: - Participants & Greenroom

public enum ParticipantKind: String, Codable, Sendable {
    case localCamera
    case screenShare
    case mediaClip
    case remoteGuest
    case virtualDemo
}

public enum StagePlacement: String, Codable, Sendable {
    case greenroom
    case onStage
}

public struct Participant: Codable, Sendable, Identifiable, Hashable {
    public static let maxOnStageCount = 10

    public var id: UUID
    public var displayName: String
    public var roleLabel: String
    public var kind: ParticipantKind
    public var placement: StagePlacement
    public var isMuted: Bool
    public var isVideoHidden: Bool
    public var isSpotlighted: Bool
    public var accentHex: String
    public var filterSettings: VideoFilterSettings
    public var virtualBackground: VirtualBackgroundMode
    public var audioGain: Float
    public var deviceUniqueID: String?

    public init(
        id: UUID = UUID(),
        displayName: String,
        roleLabel: String = "Host",
        kind: ParticipantKind,
        placement: StagePlacement = .greenroom,
        isMuted: Bool = false,
        isVideoHidden: Bool = false,
        isSpotlighted: Bool = false,
        accentHex: String = "#FF5A36",
        filterSettings: VideoFilterSettings = .init(),
        virtualBackground: VirtualBackgroundMode = .none,
        audioGain: Float = 1.0,
        deviceUniqueID: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.roleLabel = roleLabel
        self.kind = kind
        self.placement = placement
        self.isMuted = isMuted
        self.isVideoHidden = isVideoHidden
        self.isSpotlighted = isSpotlighted
        self.accentHex = accentHex
        self.filterSettings = filterSettings
        self.virtualBackground = virtualBackground
        self.audioGain = audioGain
        self.deviceUniqueID = deviceUniqueID
    }
}

// MARK: - Video Filters, Virtual/AI Backgrounds & Reactions

public enum VideoFilterPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case natural
    case peachGlow
    case sakuraDream
    case koreanMilk
    case goldenHour
    case warmStudio
    case crispDaylight
    case cinemaTealOrange
    case neonVibe
    case softBeauty
    case monochromeEditorial

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .natural: return "Natural"
        case .peachGlow: return "Peach Glow"
        case .sakuraDream: return "Sakura Dream"
        case .koreanMilk: return "Milk Skin"
        case .goldenHour: return "Golden Hour"
        case .warmStudio: return "Warm Studio"
        case .crispDaylight: return "Crisp Daylight"
        case .cinemaTealOrange: return "Cinema"
        case .neonVibe: return "Neon Vibe"
        case .softBeauty: return "Soft Glow"
        case .monochromeEditorial: return "Editorial B&W"
        }
    }
}

public enum CuteAccessoryKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case none
    case catEars
    case bunnyEars
    case sakuraCrown
    case heartCrown
    case angelHalo
    case starGlasses
    case fairySparkles

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .catEars: return "Cat Ears"
        case .bunnyEars: return "Bunny Ears"
        case .sakuraCrown: return "Sakura Crown"
        case .heartCrown: return "Heart Crown"
        case .angelHalo: return "Angel Halo"
        case .starGlasses: return "Star Glasses"
        case .fairySparkles: return "Fairy Aura"
        }
    }

    public var emoji: String {
        switch self {
        case .none: return "🚫"
        case .catEars: return "🐱"
        case .bunnyEars: return "🐰"
        case .sakuraCrown: return "🌸"
        case .heartCrown: return "💖"
        case .angelHalo: return "😇"
        case .starGlasses: return "⭐"
        case .fairySparkles: return "✨"
        }
    }
}

public enum CuteCameraFrame: String, Codable, Sendable, CaseIterable, Identifiable {
    case none
    case sakuraPetals
    case twinkleStars
    case floatingHearts
    case kawaiiRibbon

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .sakuraPetals: return "Sakura"
        case .twinkleStars: return "Twinkle"
        case .floatingHearts: return "Hearts"
        case .kawaiiRibbon: return "Ribbon"
        }
    }

    public var emoji: String {
        switch self {
        case .none: return "🚫"
        case .sakuraPetals: return "🌸"
        case .twinkleStars: return "✨"
        case .floatingHearts: return "💕"
        case .kawaiiRibbon: return "🎀"
        }
    }
}

public struct VideoFilterSettings: Codable, Sendable, Hashable {
    public var preset: VideoFilterPreset
    public var brightness: Double
    public var contrast: Double
    public var saturation: Double
    public var warmth: Double
    public var beautySmoothness: Double
    public var vignetteIntensity: Double
    public var rosyBlush: Double
    public var cuteAccessory: CuteAccessoryKind
    public var cuteFrame: CuteCameraFrame

    public init(
        preset: VideoFilterPreset = .natural,
        brightness: Double = 0.0,
        contrast: Double = 1.0,
        saturation: Double = 1.0,
        warmth: Double = 0.0,
        beautySmoothness: Double = 0.0,
        vignetteIntensity: Double = 0.0,
        rosyBlush: Double = 0.0,
        cuteAccessory: CuteAccessoryKind = .none,
        cuteFrame: CuteCameraFrame = .none
    ) {
        self.preset = preset
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.warmth = warmth
        self.beautySmoothness = beautySmoothness
        self.vignetteIntensity = vignetteIntensity
        self.rosyBlush = rosyBlush
        self.cuteAccessory = cuteAccessory
        self.cuteFrame = cuteFrame
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.preset = try c.decodeIfPresent(VideoFilterPreset.self, forKey: .preset) ?? .natural
        self.brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0.0
        self.contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1.0
        self.saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1.0
        self.warmth = try c.decodeIfPresent(Double.self, forKey: .warmth) ?? 0.0
        self.beautySmoothness = try c.decodeIfPresent(Double.self, forKey: .beautySmoothness) ?? 0.0
        self.vignetteIntensity = try c.decodeIfPresent(Double.self, forKey: .vignetteIntensity) ?? 0.0
        self.rosyBlush = try c.decodeIfPresent(Double.self, forKey: .rosyBlush) ?? 0.0
        self.cuteAccessory = try c.decodeIfPresent(CuteAccessoryKind.self, forKey: .cuteAccessory) ?? .none
        self.cuteFrame = try c.decodeIfPresent(CuteCameraFrame.self, forKey: .cuteFrame) ?? .none
    }
}

public enum VirtualBackgroundMode: Codable, Sendable, Hashable {
    case none
    case blur(radius: Double)
    case solidColor(hex: String)
    case imageFile(path: String, prompt: String?)
}

public enum ReactionEffectKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case confetti
    case applauseSpark
    case fireBurst
    case heartFloat
    case spotlightFlash

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .confetti: return "Confetti"
        case .applauseSpark: return "Sparkles"
        case .fireBurst: return "Fire Hype"
        case .heartFloat: return "Hearts"
        case .spotlightFlash: return "Strobe Pop"
        }
    }

    public var emoji: String {
        switch self {
        case .confetti: return "🎉"
        case .applauseSpark: return "✨"
        case .fireBurst: return "🔥"
        case .heartFloat: return "❤️"
        case .spotlightFlash: return "⚡"
        }
    }
}

// MARK: - Voice FX & Soundboard

public enum VoiceFXPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case clean
    case podcastWarmth
    case radioHost
    case arenaReverb
    case deepVoice
    case brightChipmunk
    case sciFiEcho

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .clean: return "Clean Mic"
        case .podcastWarmth: return "Podcast Warmth"
        case .radioHost: return "FM Radio"
        case .arenaReverb: return "Arena Hall"
        case .deepVoice: return "Deep Announcer"
        case .brightChipmunk: return "Helium Fun"
        case .sciFiEcho: return "Cosmic Echo"
        }
    }

    public var symbolName: String {
        switch self {
        case .clean: return "mic.fill"
        case .podcastWarmth: return "waveform.badge.plus"
        case .radioHost: return "radio.fill"
        case .arenaReverb: return "building.columns.fill"
        case .deepVoice: return "speaker.wave.3.fill"
        case .brightChipmunk: return "sparkles"
        case .sciFiEcho: return "dot.radiowaves.left.and.right"
        }
    }
}

public enum BuiltInSoundSynthesis: String, Codable, Sendable {
    case applause
    case airhorn
    case drumroll
    case ding
    case whoosh
    case rimshot
    case suspenseHit
    case popChime
    case taDa
    case sadTrombone
    case comedyBoing
    case censorBleep
    case laughTrack
    case recordScratch
}

public enum ComedyVoiceStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case deepUncle
    case natural
    case cartoonHigh
    case arenaEcho

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepUncle: return "เสียงทุ้มลุงฮาๆ"
        case .natural: return "เสียงปกติ"
        case .cartoonHigh: return "เสียงแหลมการ์ตูน"
        case .arenaEcho: return "เสียงก้องสนาม"
        }
    }
}

public enum SoundEffectCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case studio
    case nakhom
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .studio: return "Studio"
        case .nakhom: return "Nakhom"
        case .custom: return "Custom"
        }
    }
}

public struct SoundEffectItem: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var emoji: String
    public var colorHex: String
    public var shortcutKey: String?
    public var filePath: String?
    public var builtInSynth: BuiltInSoundSynthesis?
    public var volume: Float
    public var isFavorite: Bool
    public var category: SoundEffectCategory
    public var durationSeconds: Double?

    public init(
        id: UUID = UUID(),
        name: String,
        emoji: String,
        colorHex: String,
        shortcutKey: String? = nil,
        filePath: String? = nil,
        builtInSynth: BuiltInSoundSynthesis? = nil,
        volume: Float = 0.85,
        isFavorite: Bool = false,
        category: SoundEffectCategory? = nil,
        durationSeconds: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.colorHex = colorHex
        self.shortcutKey = shortcutKey
        self.filePath = filePath
        self.builtInSynth = builtInSynth
        self.volume = volume
        self.isFavorite = isFavorite
        self.category = category ?? (builtInSynth != nil ? .studio : .custom)
        self.durationSeconds = durationSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, emoji, colorHex, shortcutKey, filePath, builtInSynth, volume
        case isFavorite, category, durationSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.emoji = try c.decode(String.self, forKey: .emoji)
        self.colorHex = try c.decode(String.self, forKey: .colorHex)
        self.shortcutKey = try c.decodeIfPresent(String.self, forKey: .shortcutKey)
        self.filePath = try c.decodeIfPresent(String.self, forKey: .filePath)
        self.builtInSynth = try c.decodeIfPresent(BuiltInSoundSynthesis.self, forKey: .builtInSynth)
        self.volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 0.85
        self.isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        if let decodedCategory = try c.decodeIfPresent(SoundEffectCategory.self, forKey: .category) {
            self.category = decodedCategory
        } else if let path = self.filePath, path.localizedCaseInsensitiveContains("Nakhom") {
            self.category = .nakhom
        } else {
            self.category = self.builtInSynth != nil ? .studio : .custom
        }
        self.durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
    }

    public static let defaultFavoriteSynths: Set<BuiltInSoundSynthesis> = [
        .applause, .taDa, .rimshot, .comedyBoing, .censorBleep, .laughTrack
    ]

    public static let builtInDefaults: [SoundEffectItem] = [
        SoundEffectItem(name: "Applause", emoji: "👏", colorHex: "#22C55E", shortcutKey: "1", builtInSynth: .applause, isFavorite: true, category: .studio),
        SoundEffectItem(name: "Ta-Da!", emoji: "🎉", colorHex: "#F97316", shortcutKey: "2", builtInSynth: .taDa, isFavorite: true, category: .studio),
        SoundEffectItem(name: "Rimshot", emoji: "😂", colorHex: "#EC4899", shortcutKey: "3", builtInSynth: .rimshot, isFavorite: true, category: .studio),
        SoundEffectItem(name: "Sad Fail", emoji: "🎺", colorHex: "#6366F1", shortcutKey: "4", builtInSynth: .sadTrombone, isFavorite: false, category: .studio),
        SoundEffectItem(name: "Ding!", emoji: "🔔", colorHex: "#3B82F6", shortcutKey: "5", builtInSynth: .ding, isFavorite: false, category: .studio),
        SoundEffectItem(name: "Pop Chime", emoji: "✨", colorHex: "#14B8A6", shortcutKey: "6", builtInSynth: .popChime, isFavorite: false, category: .studio),
        SoundEffectItem(name: "Airhorn", emoji: "📣", colorHex: "#EF4444", shortcutKey: "7", builtInSynth: .airhorn, isFavorite: false, category: .studio),
        SoundEffectItem(name: "Drumroll", emoji: "🥁", colorHex: "#F59E0B", shortcutKey: "8", builtInSynth: .drumroll, isFavorite: false, category: .studio),
        SoundEffectItem(name: "Whoosh", emoji: "💨", colorHex: "#06B6D4", shortcutKey: "9", builtInSynth: .whoosh, isFavorite: false, category: .studio),
        SoundEffectItem(name: "Suspense", emoji: "🎬", colorHex: "#8B5CF6", shortcutKey: "0", builtInSynth: .suspenseHit, isFavorite: false, category: .studio),
        SoundEffectItem(name: "ตึ่งโป๊ะ!", emoji: "🤪", colorHex: "#F97316", builtInSynth: .comedyBoing, isFavorite: true, category: .studio),
        SoundEffectItem(name: "ปี๊บเซ็นเซอร์", emoji: "🤬", colorHex: "#EF4444", builtInSynth: .censorBleep, isFavorite: true, category: .studio),
        SoundEffectItem(name: "ขำฮาลั่น 555", emoji: "😂", colorHex: "#F59E0B", builtInSynth: .laughTrack, isFavorite: true, category: .studio),
        SoundEffectItem(name: "เอ๊ะ?! Scratch", emoji: "💿", colorHex: "#EC4899", builtInSynth: .recordScratch, isFavorite: false, category: .studio)
    ]
}

// MARK: - Branding & Media

public struct BrandingKit: Codable, Sendable, Hashable {
    public var primaryColorHex: String
    public var accentColorHex: String
    public var logo: LogoConfig?
    public var banners: [BannerItem]
    public var overlays: [OverlayItem]
    public var mediaClips: [MediaAssetRef]
    public var virtualBackgrounds: [VirtualBackgroundAsset]

    public init(
        primaryColorHex: String = "#FF5A36",
        accentColorHex: String = "#181C2E",
        logo: LogoConfig? = nil,
        banners: [BannerItem] = [],
        overlays: [OverlayItem] = [],
        mediaClips: [MediaAssetRef] = [],
        virtualBackgrounds: [VirtualBackgroundAsset] = []
    ) {
        self.primaryColorHex = primaryColorHex
        self.accentColorHex = accentColorHex
        self.logo = logo
        self.banners = banners
        self.overlays = overlays
        self.mediaClips = mediaClips
        self.virtualBackgrounds = virtualBackgrounds
    }

    public static let `default` = BrandingKit(
        primaryColorHex: "#FF5A36",
        accentColorHex: "#161B2E",
        banners: [
            BannerItem(
                title: "Welcome to StreamRanger Live!",
                subtitle: "Drop your questions in chat — we're live across platforms",
                style: .lowerThird
            ),
            BannerItem(
                title: "LIVE NOW • Subscribe & hit the bell • New episodes every week • Ask anything in live chat!",
                subtitle: "",
                style: .ticker
            )
        ]
    )
}

public enum CornerPlacement: String, Codable, Sendable, CaseIterable, Identifiable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
}

public struct LogoConfig: Codable, Sendable, Hashable {
    public var filePath: String
    public var placement: CornerPlacement
    public var scale: Double
    public var opacity: Double

    public init(filePath: String, placement: CornerPlacement = .topRight, scale: Double = 0.14, opacity: Double = 0.92) {
        self.filePath = filePath
        self.placement = placement
        self.scale = scale
        self.opacity = opacity
    }
}

public enum BannerStyle: String, Codable, Sendable, CaseIterable {
    case lowerThird
    case ticker
    case minimalTag
}

public struct BannerItem: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var title: String
    public var subtitle: String
    public var style: BannerStyle

    public init(id: UUID = UUID(), title: String, subtitle: String = "", style: BannerStyle = .lowerThird) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.style = style
    }
}

public struct OverlayItem: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var filePath: String
    public var opacity: Double

    public init(id: UUID = UUID(), name: String, filePath: String, opacity: Double = 1.0) {
        self.id = id
        self.name = name
        self.filePath = filePath
        self.opacity = opacity
    }
}

public enum MediaClipKind: String, Codable, Sendable {
    case intro
    case outro
    case bumper
    case preRecorded
}

public struct MediaAssetRef: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var filePath: String
    public var kind: MediaClipKind
    public var durationSeconds: Double

    public init(id: UUID = UUID(), name: String, filePath: String, kind: MediaClipKind, durationSeconds: Double = 0) {
        self.id = id
        self.name = name
        self.filePath = filePath
        self.kind = kind
        self.durationSeconds = durationSeconds
    }
}

public struct VirtualBackgroundAsset: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var filePath: String
    public var prompt: String?
    public var isAIGenerated: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        filePath: String,
        prompt: String? = nil,
        isAIGenerated: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.filePath = filePath
        self.prompt = prompt
        self.isAIGenerated = isAIGenerated
        self.createdAt = createdAt
    }
}

// MARK: - Audience Engagement (Chat, Polls, QR Codes)

public enum ChatPlatform: String, Codable, Sendable, CaseIterable, Identifiable {
    case youtube
    case linkedin
    case kick
    case custom
    case simulated

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .youtube: return "YouTube"
        case .linkedin: return "LinkedIn"
        case .kick: return "Kick"
        case .custom: return "RTMP"
        case .simulated: return "Studio Sim"
        }
    }

    public var badgeHex: String {
        switch self {
        case .youtube: return "#FF0033"
        case .linkedin: return "#0A66C2"
        case .kick: return "#53FC18"
        case .custom: return "#8B5CF6"
        case .simulated: return "#FF5A36"
        }
    }
}

public struct UnifiedChatMessage: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var externalID: String
    public var platform: ChatPlatform
    public var authorName: String
    public var authorHandle: String?
    public var text: String
    public var timestamp: Date
    public var isHighlighted: Bool

    public init(
        id: UUID = UUID(),
        externalID: String = UUID().uuidString,
        platform: ChatPlatform,
        authorName: String,
        authorHandle: String? = nil,
        text: String,
        timestamp: Date = Date(),
        isHighlighted: Bool = false
    ) {
        self.id = id
        self.externalID = externalID
        self.platform = platform
        self.authorName = authorName
        self.authorHandle = authorHandle
        self.text = text
        self.timestamp = timestamp
        self.isHighlighted = isHighlighted
    }
}

public enum ChatOverlayPosition: String, Codable, Sendable, CaseIterable, Identifiable {
    case right
    case left

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .right: return "Right"
        case .left: return "Left"
        }
    }
}

public enum ChatOverlayBackdrop: String, Codable, Sendable, CaseIterable, Identifiable {
    case transparent
    case softGradient
    case glassCards

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .transparent: return "Transparent"
        case .softGradient: return "Soft Scrim"
        case .glassCards: return "Glass Pills"
        }
    }
}

public enum ChatUsernameStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case memberGreen
    case colorful
    case platformColor

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .memberGreen: return "Green @Handle"
        case .colorful: return "Colorful"
        case .platformColor: return "Platform"
        }
    }
}

/// Configuration for the floating transparent live-chat overlay rendered directly on the broadcast stage
/// (YouTube / Twitch OBS style: colored `@username` + member badge + crisp shadowed Thai/English text).
public struct LiveChatOverlayConfig: Codable, Sendable, Hashable {
    public var isVisible: Bool
    public var position: ChatOverlayPosition
    public var backdrop: ChatOverlayBackdrop
    public var usernameStyle: ChatUsernameStyle
    public var maxMessages: Int
    public var fontSize: Double
    public var showBadges: Bool
    public var showAtPrefix: Bool

    public init(
        isVisible: Bool = false,
        position: ChatOverlayPosition = .right,
        backdrop: ChatOverlayBackdrop = .transparent,
        usernameStyle: ChatUsernameStyle = .memberGreen,
        maxMessages: Int = 7,
        fontSize: Double = 34,
        showBadges: Bool = true,
        showAtPrefix: Bool = true
    ) {
        self.isVisible = isVisible
        self.position = position
        self.backdrop = backdrop
        self.usernameStyle = usernameStyle
        self.maxMessages = maxMessages
        self.fontSize = fontSize
        self.showBadges = showBadges
        self.showAtPrefix = showAtPrefix
    }
}

public struct PollOption: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var label: String
    public var votes: Int

    public init(id: UUID = UUID(), label: String, votes: Int = 0) {
        self.id = id
        self.label = label
        self.votes = votes
    }
}

public struct LivePoll: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var question: String
    public var options: [PollOption]
    public var isVisibleOnStage: Bool
    public var isAcceptingVotes: Bool

    public init(
        id: UUID = UUID(),
        question: String,
        options: [PollOption],
        isVisibleOnStage: Bool = false,
        isAcceptingVotes: Bool = true
    ) {
        self.id = id
        self.question = question
        self.options = options
        self.isVisibleOnStage = isVisibleOnStage
        self.isAcceptingVotes = isAcceptingVotes
    }

    public var totalVotes: Int {
        options.reduce(0) { $0 + $1.votes }
    }
}

public struct QRCodeOverlay: Codable, Sendable, Hashable {
    public var urlString: String
    public var caption: String
    public var placement: CornerPlacement
    public var isVisible: Bool

    public init(
        urlString: String = "https://streamranger.app",
        caption: String = "Scan to Join!",
        placement: CornerPlacement = .topLeft,
        isVisible: Bool = false
    ) {
        self.urlString = urlString
        self.caption = caption
        self.placement = placement
        self.isVisible = isVisible
    }
}

// MARK: - Host & Team Tools

public struct TeleprompterScript: Codable, Sendable, Hashable {
    public var title: String
    public var body: String
    public var wordsPerMinute: Double
    public var fontSize: Double
    public var isMirrored: Bool

    public init(
        title: String = "Show Rundown",
        body: String = "Welcome everyone to today's live show!\n\n1. Quick check-in with chat — tell us where you're tuning in from.\n2. Live product demo & walkthrough.\n3. Audience Q&A and live poll.\n4. Wrap up & scan the QR code for show notes.",
        wordsPerMinute: Double = 130,
        fontSize: Double = 28,
        isMirrored: Bool = false
    ) {
        self.title = title
        self.body = body
        self.wordsPerMinute = wordsPerMinute
        self.fontSize = fontSize
        self.isMirrored = isMirrored
    }

    public static let `default` = TeleprompterScript()
}

public struct StudioNote: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var title: String
    public var content: String
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String, content: String, updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.content = content
        self.updatedAt = updatedAt
    }
}

// MARK: - Multistreaming Destinations

public enum StreamPlatform: String, Codable, Sendable, CaseIterable, Identifiable {
    case youtube
    case linkedin
    case kick
    case customRTMP

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .youtube: return "YouTube Live"
        case .linkedin: return "LinkedIn Live"
        case .kick: return "Kick"
        case .customRTMP: return "Custom RTMP"
        }
    }

    public var defaultRTMPURL: String {
        switch self {
        case .youtube: return "rtmps://a.rtmps.youtube.com/live2"
        case .linkedin: return "rtmps://1-rtmp.linkedin.com/live"
        case .kick: return "rtmps://fa723fc1b171.global-contribute.live-video.net/app"
        case .customRTMP: return "rtmp://127.0.0.1:1935/live"
        }
    }

    public var accentHex: String {
        switch self {
        case .youtube: return "#FF0033"
        case .linkedin: return "#0A66C2"
        case .kick: return "#53FC18"
        case .customRTMP: return "#8B5CF6"
        }
    }
}

public struct StreamDestination: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var platform: StreamPlatform
    public var rtmpURL: String
    public var streamKeyIdentifier: String
    public var isEnabledForGoLive: Bool
    public var chatChannelIdentifier: String?

    public init(
        id: UUID = UUID(),
        name: String,
        platform: StreamPlatform,
        rtmpURL: String? = nil,
        streamKeyIdentifier: String? = nil,
        isEnabledForGoLive: Bool = true,
        chatChannelIdentifier: String? = nil
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.rtmpURL = rtmpURL ?? platform.defaultRTMPURL
        self.streamKeyIdentifier = streamKeyIdentifier ?? "streamkey.\(id.uuidString)"
        self.isEnabledForGoLive = isEnabledForGoLive
        self.chatChannelIdentifier = chatChannelIdentifier
    }
}

public enum DestinationConnectionState: String, Codable, Sendable {
    case idle
    case connecting
    case live
    case reconnecting
    case stopping
    case error
}

public struct DestinationTelemetry: Sendable, Hashable {
    public var destinationID: UUID
    public var state: DestinationConnectionState
    public var bitrateKbps: Double
    public var fps: Double
    public var droppedFrames: Int
    public var bytesSent: UInt64
    public var startedAt: Date?
    public var lastError: String?

    public init(
        destinationID: UUID,
        state: DestinationConnectionState = .idle,
        bitrateKbps: Double = 0,
        fps: Double = 0,
        droppedFrames: Int = 0,
        bytesSent: UInt64 = 0,
        startedAt: Date? = nil,
        lastError: String? = nil
    ) {
        self.destinationID = destinationID
        self.state = state
        self.bitrateKbps = bitrateKbps
        self.fps = fps
        self.droppedFrames = droppedFrames
        self.bytesSent = bytesSent
        self.startedAt = startedAt
        self.lastError = lastError
    }
}

// MARK: - Recording & Scheduled Pre-Recorded Streams

public enum RecordingVideoCodec: String, Codable, Sendable, CaseIterable, Identifiable {
    case hevc
    case h264
    case proRes422

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hevc: return "HEVC (10-bit / Compact 4K)"
        case .h264: return "H.264 (Universal)"
        case .proRes422: return "Apple ProRes 422 (Edit Ready)"
        }
    }
}

public struct RecordingConfig: Codable, Sendable, Hashable {
    public var resolution: ResolutionTier
    public var codec: RecordingVideoCodec
    public var recordSeparateVideoTracks: Bool
    public var recordUncompressedAudioStems: Bool
    public var outputDirectoryPath: String

    public init(
        resolution: ResolutionTier = .uhd4k,
        codec: RecordingVideoCodec = .hevc,
        recordSeparateVideoTracks: Bool = true,
        recordUncompressedAudioStems: Bool = true,
        outputDirectoryPath: String = ""
    ) {
        self.resolution = resolution
        self.codec = codec
        self.recordSeparateVideoTracks = recordSeparateVideoTracks
        self.recordUncompressedAudioStems = recordUncompressedAudioStems
        self.outputDirectoryPath = outputDirectoryPath
    }
}

public enum RecordingLifecycleState: String, Sendable {
    case idle
    case recording
    case paused
    case finalizing
}

public struct ScheduledStreamItem: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var title: String
    public var mediaFilePath: String
    public var scheduledStart: Date
    public var durationSeconds: Double
    public var destinationIDs: [UUID]

    public init(
        id: UUID = UUID(),
        title: String,
        mediaFilePath: String,
        scheduledStart: Date,
        durationSeconds: Double,
        destinationIDs: [UUID] = []
    ) {
        self.id = id
        self.title = title
        self.mediaFilePath = mediaFilePath
        self.scheduledStart = scheduledStart
        self.durationSeconds = durationSeconds
        self.destinationIDs = destinationIDs
    }
}

// MARK: - Workspace / Team Metadata (Phase 5 Ready)

public enum TeamSeatRole: String, Codable, Sendable {
    case owner
    case producer
    case host
    case coHost
    case editor
}

public struct WorkspaceSummary: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var seatRole: TeamSeatRole
    public var ssoProviderName: String?

    public init(id: UUID = UUID(), name: String, seatRole: TeamSeatRole = .owner, ssoProviderName: String? = nil) {
        self.id = id
        self.name = name
        self.seatRole = seatRole
        self.ssoProviderName = ssoProviderName
    }
}
