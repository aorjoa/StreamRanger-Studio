import AppKit
import SwiftUI

enum StudioCustomIcon: String, CaseIterable, Sendable {
    // Batch 1 (Core 12)
    case goLive = "icon_go_live"
    case record = "icon_record"
    case shareScreen = "icon_share_screen"
    case teleprompter = "icon_teleprompter"
    case inviteGuest = "icon_invite_guest"
    case cuteCam = "icon_cute_cam"
    case soundboard = "icon_soundboard"
    case aiBackdrop = "icon_ai_backdrop"
    case chat = "icon_chat"
    case brand = "icon_brand"
    case poll = "icon_poll"
    case qrCode = "icon_qr_code"

    // Batch 2 (All 22 Remaining Studio Buttons)
    case sidebarToggle = "icon_sidebar_toggle"
    case landscape16x9 = "icon_landscape_16_9"
    case portrait9x16 = "icon_portrait_9_16"
    case newStudio = "icon_new_studio"
    case sceneFolder = "icon_scene_folder"
    case recordings = "icon_recordings"
    case layoutSolo = "icon_layout_solo"
    case layoutSplit = "icon_layout_split"
    case layoutGrid = "icon_layout_grid"
    case layoutPiP = "icon_layout_pip"
    case layoutScreenHost = "icon_layout_screen_host"
    case layoutScreenStrip = "icon_layout_screen_strip"
    case micOn = "icon_mic_on"
    case micOff = "icon_mic_off"
    case speakerOn = "icon_speaker_on"
    case speakerOff = "icon_speaker_off"
    case camOn = "icon_cam_on"
    case camOff = "icon_cam_off"
    case importLogo = "icon_import_logo"
    case playClip = "icon_play_clip"
    case voiceFX = "icon_voice_fx"
    case audioMixer = "icon_audio_mixer"
    case studioNotes = "icon_studio_notes"
    case teamWorkspace = "icon_team_workspace"

    // Batch 3 (Vibe Panel — AR, Frames, Filters, Reactions, Soundboard: 38 icons)
    case arNone = "icon_ar_none"
    case arCatEars = "icon_ar_cat_ears"
    case arBunnyEars = "icon_ar_bunny_ears"
    case arSakuraCrown = "icon_ar_sakura_crown"
    case arHeartCrown = "icon_ar_heart_crown"
    case arAngelHalo = "icon_ar_angel_halo"
    case arStarGlasses = "icon_ar_star_glasses"
    case arFairyAura = "icon_ar_fairy_aura"

    case frameSakura = "icon_frame_sakura"
    case frameTwinkle = "icon_frame_twinkle"
    case frameHearts = "icon_frame_hearts"
    case frameRibbon = "icon_frame_ribbon"

    case filterNatural = "icon_filter_natural"
    case filterPeach = "icon_filter_peach"
    case filterSakura = "icon_filter_sakura"
    case filterMilk = "icon_filter_milk"
    case filterGolden = "icon_filter_golden"
    case filterWarm = "icon_filter_warm"
    case filterDaylight = "icon_filter_daylight"
    case filterCinema = "icon_filter_cinema"
    case filterNeon = "icon_filter_neon"
    case filterSoft = "icon_filter_soft"
    case filterBW = "icon_filter_bw"

    case reactConfetti = "icon_react_confetti"
    case reactSparkles = "icon_react_sparkles"
    case reactFire = "icon_react_fire"
    case reactHearts = "icon_react_hearts"
    case reactStrobe = "icon_react_strobe"

    case sfxApplause = "icon_sfx_applause"
    case sfxTaDa = "icon_sfx_tada"
    case sfxRimshot = "icon_sfx_rimshot"
    case sfxSadFail = "icon_sfx_sad_fail"
    case sfxDing = "icon_sfx_ding"
    case sfxPopChime = "icon_sfx_pop_chime"
    case sfxAirhorn = "icon_sfx_airhorn"
    case sfxDrumroll = "icon_sfx_drumroll"
    case sfxWhoosh = "icon_sfx_whoosh"
    case sfxSuspense = "icon_sfx_suspense"
    case sfxBoing = "icon_sfx_boing"
    case sfxBleep = "icon_sfx_bleep"
    case sfxLaugh = "icon_sfx_laugh"
    case sfxScratch = "icon_sfx_scratch"
    case sfxVoicePad = "icon_sfx_voice_pad"

    var fallbackSymbol: String {
        switch self {
        case .goLive: return "dot.radiowaves.left.and.right"
        case .record: return "record.circle.fill"
        case .shareScreen: return "rectangle.on.rectangle"
        case .teleprompter: return "text.viewfinder"
        case .inviteGuest: return "person.badge.plus"
        case .cuteCam: return "sparkles"
        case .soundboard: return "speaker.wave.3.fill"
        case .aiBackdrop: return "wand.and.stars"
        case .chat: return "bubble.left.and.text.bubble.right.fill"
        case .brand: return "paintbrush.pointed.fill"
        case .poll: return "chart.bar.fill"
        case .qrCode: return "qrcode"
        case .sidebarToggle: return "sidebar.left"
        case .landscape16x9: return "rectangle.fill"
        case .portrait9x16: return "rectangle.portrait.fill"
        case .newStudio: return "tv.fill"
        case .sceneFolder: return "folder.fill"
        case .recordings: return "film.stack.fill"
        case .layoutSolo: return "rectangle.inset.filled"
        case .layoutSplit: return "rectangle.split.2x1"
        case .layoutGrid: return "square.grid.2x2"
        case .layoutPiP: return "pip.fill"
        case .layoutScreenHost: return "rectangle.inset.bottomright.filled"
        case .layoutScreenStrip: return "rectangle.split.3x1"
        case .micOn: return "mic.fill"
        case .micOff: return "mic.slash.fill"
        case .speakerOn: return "speaker.wave.2.fill"
        case .speakerOff: return "speaker.slash.fill"
        case .camOn: return "video.fill"
        case .camOff: return "video.slash.fill"
        case .importLogo: return "photo.badge.plus"
        case .playClip: return "play.rectangle.fill"
        case .voiceFX: return "waveform.badge.plus"
        case .audioMixer: return "slider.horizontal.3"
        case .studioNotes: return "note.text"
        case .teamWorkspace: return "person.2.badge.key.fill"
        default: return "sparkles"
        }
    }
}

private final class StudioIconImageCache: @unchecked Sendable {
    static let shared = StudioIconImageCache()
    private let lock = NSLock()
    private var cache: [String: NSImage] = [:]

    func image(named name: String) -> NSImage? {
        if let cached = lock.withLock({ cache[name] }) {
            return cached
        }
        let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Icons")
        guard let url, let img = NSImage(contentsOf: url) else {
            return nil
        }
        lock.withLock { cache[name] = img }
        return img
    }
}

struct StudioIconView: View {
    let icon: StudioCustomIcon
    var size: CGFloat = 24

    var body: some View {
        if let nsImage = StudioIconImageCache.shared.image(named: icon.rawValue) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: icon.fallbackSymbol)
                .font(.system(size: size * 0.72, weight: .semibold))
                .frame(width: size, height: size)
        }
    }
}

/// Centralized broadcast studio design system prioritizing legibility at arm's length,
/// generous click targets (36–68pt), crisp surface separation, and high-contrast live states.
enum StudioTheme {
    // Surfaces
    static let canvasBg = Color(red: 0.055, green: 0.065, blue: 0.105)
    static let chromeBg = Color(red: 0.085, green: 0.098, blue: 0.148)
    static let panelBg = Color(red: 0.072, green: 0.084, blue: 0.130)
    static let cardBg = Color.white.opacity(0.065)
    static let cardElevatedBg = Color.white.opacity(0.10)
    static let hairline = Color.white.opacity(0.12)

    // Accents
    static let coral = Color(red: 1.0, green: 0.36, blue: 0.22)
    static let liveRed = Color(red: 0.94, green: 0.20, blue: 0.22)
    static let liveGreen = Color(red: 0.16, green: 0.80, blue: 0.44)
    static let amber = Color(red: 0.98, green: 0.68, blue: 0.18)
    static let cyan = Color(red: 0.14, green: 0.78, blue: 0.92)

    // Typography Scale (Large, Glanceable Broadcast Hierarchy)
    static let appTitleFont = Font.system(size: 19, weight: .bold, design: .rounded)
    static let sectionHeaderFont = Font.system(size: 12, weight: .bold, design: .rounded)
    static let cardTitleFont = Font.system(size: 15, weight: .semibold)
    static let bodyFont = Font.system(size: 14, weight: .regular)
    static let bodyMediumFont = Font.system(size: 14, weight: .medium)
    static let buttonFont = Font.system(size: 14, weight: .semibold)
    static let buttonLargeFont = Font.system(size: 15, weight: .bold)
    static let subtitleFont = Font.system(size: 13, weight: .regular)
    static let badgeFont = Font.system(size: 11, weight: .bold)

    static func color(fromHex hex: String, fallback: Color = coral) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&int), cleaned.count == 6 else {
            return fallback
        }
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

struct StudioCard<Content: View>: View {
    var accentBorder: Color? = nil
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudioTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accentBorder ?? StudioTheme.hairline, lineWidth: accentBorder == nil ? 1 : 1.5)
        )
    }
}

struct StudioSectionHeader: View {
    let title: String
    var systemImage: String? = nil
    var customIcon: StudioCustomIcon? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 8) {
            if let customIcon {
                StudioIconView(icon: customIcon, size: 22)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tint)
            }
            Text(title.uppercased())
                .font(StudioTheme.sectionHeaderFont)
                .tracking(0.8)
                .foregroundStyle(tint)
        }
    }
}

struct StudioPrimaryButtonStyle: ButtonStyle {
    var fill: Color = StudioTheme.coral
    var minHeight: CGFloat = 40
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StudioTheme.buttonFont)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
            .background(fill.opacity(configuration.isPressed ? 0.80 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct StudioSecondaryButtonStyle: ButtonStyle {
    var isActive: Bool = false
    var activeColor: Color = StudioTheme.coral
    var minHeight: CGFloat = 38
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StudioTheme.buttonFont)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
            .background(
                (isActive ? activeColor.opacity(0.28) : Color.white.opacity(0.09))
                    .opacity(configuration.isPressed ? 0.75 : 1.0)
            )
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(isActive ? activeColor : Color.white.opacity(0.14), lineWidth: isActive ? 1.5 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
