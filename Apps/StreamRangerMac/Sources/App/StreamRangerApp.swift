import AppKit
import CoreImage
import StreamRangerCore
import StreamRangerMedia
import SwiftUI

@main
struct StreamRangerApp: App {
    @NSApplicationDelegateAdaptor(StreamRangerAppDelegate.self) private var appDelegate
    @State private var studioVM = StudioViewModel()

    var body: some Scene {
        WindowGroup("StreamRanger Studio") {
            BroadcastStudioView(vm: studioVM)
                .frame(minWidth: 1360, minHeight: 840)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1560, height: 960)
        .commands {
            CommandMenu("Studio") {
                Button("Toggle Orientation (16:9 / 9:16)") {
                    studioVM.setOrientation(studioVM.activeStudio.orientation == .landscape ? .portrait : .landscape)
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button("Copy Guest Invite Link") {
                    studioVM.copyGuestInviteLink()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Divider()

                ForEach(Array(studioVM.activeStudio.soundboard.prefix(8).enumerated()), id: \.element.id) { idx, item in
                    Button("SFX: \(item.emoji) \(item.name)") {
                        studioVM.triggerSoundEffect(item)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: [.command, .option])
                }
            }
        }

        Window("Teleprompter HUD", id: "teleprompter") {
            TeleprompterWindowView(vm: studioVM)
                .frame(minWidth: 520, minHeight: 240)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 680, height: 300)
        .windowLevel(.floating)

        Settings {
            StudioSettingsView(vm: studioVM)
                .frame(width: 520, height: 380)
                .preferredColorScheme(.dark)
        }
    }
}

@MainActor
final class StreamRangerAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--export-screenshots"), idx + 1 < args.count else {
            return
        }
        let outDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            Self.exportDocumentationScreenshots(to: outDir)
            NSApp.terminate(nil)
        }
    }

    private static func exportDocumentationScreenshots(to outDir: URL) {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let vm = StudioViewModel()
        vm.compositor?.stop()
        vm.cameraSource.stop()
        vm.audioEngine.stop()
        vm.document = StudioRepository.makeStarterDocument()
        vm.activeStudioID = vm.document.studios.first?.id

        // Add guests on stage for a lively multi-participant showcase
        if vm.participants.count >= 2 {
            vm.participants[1].placement = .onStage
        }
        vm.addDemoGuestToGreenroom()

        // 1. Main Studio + Cute Cam AR + Soundboard (16:9 Split)
        vm.setLayout(.sideBySide)
        vm.selectedParticipantID = vm.participants.first?.id
        vm.applyOneClickCuteMode()
        if let firstBanner = vm.activeStudio.branding.banners.first {
            vm.toggleBanner(firstBanner.id)
        }
        vm.lastStatusMessage = "✨ Cute Cam Active • 16:9 1080p60 Metal Compositor Ready"
        renderShot(vm: vm, tab: .vibe, filename: "studio-main-vibe.png", in: outDir)

        // 2. Audience Engagement (Floating Live Chat Overlay + QR Code)
        vm.setLayout(.solo)
        let sampleChats = [
            UnifiedChatMessage(platform: .youtube, authorName: "demo_chai", authorHandle: "demo_chai", text: "ภาพคมชัดมากครับ ไลฟ์ลื่นสุดๆ"),
            UnifiedChatMessage(platform: .youtube, authorName: "demo_pleng", authorHandle: "demo_pleng", text: "หูแมวกับซากุระน่ารักมากเลย <3"),
            UnifiedChatMessage(platform: .youtube, authorName: "demo_tonkhao", authorHandle: "demo_tonkhao", text: "กดเสียงตึ่งโป๊ะให้หน่อยครับ 5555"),
            UnifiedChatMessage(platform: .youtube, authorName: "demo_breeze", authorHandle: "demo_breeze", text: "เสียงไมค์ใสกิ๊ง ไม่กระตุกเลย XD"),
            UnifiedChatMessage(platform: .kick, authorName: "demo_momo", authorHandle: "demo_momo", text: "ลองสลับเป็นแนวตั้ง 9:16 ให้ดูหน่อย"),
            UnifiedChatMessage(platform: .youtube, authorName: "demo_natt", authorHandle: "demo_natt", text: "ชอบแชทลอยแบบโปร่งใส อ่านง่ายมาก!"),
            UnifiedChatMessage(platform: .youtube, authorName: "demo_kwan", authorHandle: "demo_kwan", text: "5555555 สตูดิโอนี้ครบเครื่องจริงๆ")
        ]
        vm.chatMessages = sampleChats
        vm.liveChatOverlay.isVisible = true
        vm.pinnedComment = nil
        vm.activePoll.isVisibleOnStage = false
        vm.qrCode.isVisible = true
        vm.lastStatusMessage = "Floating transparent live chat overlay active (Right • Green @Handle)"
        renderShot(vm: vm, tab: .engagement, filename: "studio-engagement.png", in: outDir)

        // 3. Vertical 9:16 Portrait Mode + Multistream Destinations & Mixer
        vm.liveChatOverlay.isVisible = false
        vm.pinnedComment = nil
        vm.activePoll.isVisibleOnStage = false
        vm.qrCode.isVisible = false
        vm.setOrientation(.portrait)
        vm.setLayout(.sideBySide)
        vm.audioMeters = AudioMeterSnapshot(hostMicLevel: 0.62, soundboardLevel: 0.35, masterLevel: 0.68)
        vm.lastStatusMessage = "Switched canvas to Portrait (9:16) — Ready to multistream"
        renderShot(vm: vm, tab: .destinations, filename: "studio-vertical-multistream.png", in: outDir)
    }

    private static func renderShot(vm: StudioViewModel, tab: InspectorTab, filename: String, in outDir: URL) {
        let previewImg = renderCompositorImage(vm: vm)
        let root = BroadcastStudioView(vm: vm, initialTab: tab, snapshotPreviewImage: previewImg)
            .frame(width: 1520, height: 920)
            .preferredColorScheme(.dark)

        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(x: 0, y: 0, width: 1520, height: 920)
        hosting.appearance = NSAppearance(named: .darkAqua)

        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1520, height: 920),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return }
        try? pngData.write(to: outDir.appendingPathComponent(filename), options: [.atomic])
        window.close()
    }

    private static func renderCompositorImage(vm: StudioViewModel) -> NSImage? {
        guard let comp = vm.compositor else { return nil }
        let studio = vm.activeStudio
        let scene = vm.activeScene ?? StudioScene(name: "Default")
        let snap = CompositorSnapshot(
            orientation: studio.orientation,
            resolution: .hd1080,
            layout: scene.layout,
            customSlots: scene.customSlots,
            backgroundColorHex: scene.backgroundColorHex,
            participants: vm.participants,
            branding: studio.branding,
            showLogo: scene.showLogo,
            activeBanner: vm.activeBanner,
            activeOverlay: vm.activeOverlay,
            pinnedComment: vm.pinnedComment,
            liveChatMessages: Array(vm.chatMessages.suffix(vm.liveChatOverlay.maxMessages)),
            liveChatOverlay: vm.liveChatOverlay,
            activePoll: vm.activePoll,
            qrCode: vm.qrCode
        )
        guard let rendered = comp.renderFrame(
            snapshot: snap,
            frames: [:],
            reactions: [ActiveReactionBurst(kind: .confetti, startedAt: 0.0)],
            at: 0.7
        ),
        let cgImage = comp.ciContext.createCGImage(rendered.image, from: rendered.image.extent) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: rendered.image.extent.size)
    }
}
