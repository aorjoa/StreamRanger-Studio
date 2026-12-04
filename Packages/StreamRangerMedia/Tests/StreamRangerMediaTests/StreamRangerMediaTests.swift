import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import StreamRangerCore
import Testing
@testable import StreamRangerMedia

@Suite("StreamRangerMedia Tests")
struct StreamRangerMediaTests {

    @Test("MetalCompositor renders valid 16:9 and 9:16 CVPixelBuffers with overlays, polls, comments, and QR code")
    func testCompositorLandscapeAndPortrait() throws {
        let compositor = try MetalCompositor()
        let host = Participant(displayName: "Alex Host", roleLabel: "Host", kind: .localCamera, placement: .onStage)
        let guest = Participant(displayName: "Maya Guest", roleLabel: "Guest", kind: .remoteGuest, placement: .onStage)

        for orientation in CanvasOrientation.allCases {
            let snapshot = CompositorSnapshot(
                orientation: orientation,
                resolution: .hd1080,
                layout: .sideBySide,
                participants: [host, guest],
                branding: .default,
                activeBanner: BrandingKit.default.banners.first,
                pinnedComment: UnifiedChatMessage(
                    platform: .youtube,
                    authorName: "DevViewer",
                    text: "This macOS native studio looks crisp!"
                ),
                activePoll: LivePoll(
                    question: "Next topic?",
                    options: [PollOption(label: "Metal Shaders", votes: 14), PollOption(label: "Cloudflare SFU", votes: 9)],
                    isVisibleOnStage: true
                ),
                qrCode: QRCodeOverlay(urlString: "https://streamranger.app/live", caption: "Join Live", isVisible: true)
            )

            let rendered = compositor.renderFrame(
                snapshot: snapshot,
                frames: [:],
                reactions: [ActiveReactionBurst(kind: .confetti, startedAt: 0.0)],
                at: 0.5
            )
            #expect(rendered != nil)
            let expectedSize = orientation.pixelSize(for: .hd1080)
            #expect(CVPixelBufferGetWidth(rendered!.pixelBuffer) == Int(expectedSize.width))
            #expect(CVPixelBufferGetHeight(rendered!.pixelBuffer) == Int(expectedSize.height))
        }
    }

    @Test("CuteARRenderer and Kawaii Beauty filters render all accessories and frames cleanly")
    func testCuteARAndBeautyFilters() throws {
        let compositor = try MetalCompositor()
        for accessory in CuteAccessoryKind.allCases {
            for frame in CuteCameraFrame.allCases {
                let host = Participant(
                    displayName: "Cute Host",
                    kind: .localCamera,
                    placement: .onStage,
                    filterSettings: VideoFilterSettings(
                        preset: .peachGlow,
                        beautySmoothness: 0.5,
                        rosyBlush: 0.6,
                        cuteAccessory: accessory,
                        cuteFrame: frame
                    )
                )
                let snap = CompositorSnapshot(orientation: .landscape, resolution: .hd1080, layout: .solo, participants: [host])
                let rendered = compositor.renderFrame(snapshot: snap, frames: [:], at: 1.2)
                #expect(rendered != nil)
            }
        }
    }

    @Test("SoundboardSynthesizer generates normalized stereo broadcast-ready buffers for all 14 built-in SFX")
    func testSoundboardSynthesizer() {
        let synth = SoundboardSynthesizer()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

        #expect(SoundEffectItem.builtInDefaults.count == 14)
        for item in SoundEffectItem.builtInDefaults {
            let buffer = synth.makeBuffer(for: item, format: format)
            #expect(buffer != nil)
            #expect(buffer!.frameLength > 20_000)
            let left = buffer!.floatChannelData![0]
            let right = buffer!.floatChannelData![1]
            var peak: Float = 0
            for i in 0..<Int(buffer!.frameLength) {
                peak = max(peak, abs(left[i]), abs(right[i]))
            }
            #expect(peak >= 0.45 && peak <= 0.95, "Expected broadcast-normalized peak for \(item.name), got \(peak)")
        }
    }

    @Test("SoundboardSynthesizer generates custom Thai comedy voice pad WAV locally")
    func testCustomThaiVoicePadGeneration() throws {
        let tmpWAV = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamRangerVoicePadTest-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: tmpWAV) }

        try SoundboardSynthesizer.generateVoicePadWAV(phrase: "โอ๊ยยย ตึ่งโป๊ะ!", style: .deepUncle, outputURL: tmpWAV)
        #expect(FileManager.default.fileExists(atPath: tmpWAV.path))

        let synth = SoundboardSynthesizer()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let item = SoundEffectItem(name: "โอ๊ยยย!", emoji: "🗣️", colorHex: "#F97316", filePath: tmpWAV.path)
        let buffer = synth.makeBuffer(for: item, format: format)
        #expect(buffer != nil)
        #expect(buffer!.frameLength > 10_000)
    }

    @Test("StudioAudioEngine handles rapid overlapping soundboard triggers and mid-flight restarts without crashing")
    func testStudioAudioEngineRapidTriggerStress() async throws {
        let engine = StudioAudioEngine()
        try engine.start(enableMicrophone: false)
        defer { engine.stop() }

        let items = SoundEffectItem.builtInDefaults
        engine.prewarmSoundboard(items)

        // Rapidly fire 30 overlapping triggers across all 10 pads + mid-flight restart
        for i in 0..<30 {
            engine.triggerSoundEffect(items[i % items.count])
            if i == 12 {
                try? engine.start(enableMicrophone: false)
            }
            if i == 20 {
                engine.applyVoiceFX(.podcastWarmth)
            }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        try await Task.sleep(nanoseconds: 250_000_000)
        #expect(engine.masterAudioFormat.sampleRate > 0)
    }

    @Test("OverlayRenderer renders transparent floating Thai+English live chat overlay across styles and orientations")
    func testFloatingLiveChatOverlay() {
        let renderer = OverlayRenderer()
        let messages = [
            UnifiedChatMessage(platform: .youtube, authorName: "demo_chai", authorHandle: "demo_chai", text: "ภาพคมชัดมากครับ"),
            UnifiedChatMessage(platform: .youtube, authorName: "demo_pleng", authorHandle: "demo_pleng", text: "หูแมวกับซากุระน่ารักมากเลย <3"),
            UnifiedChatMessage(platform: .kick, authorName: "demo_tonkhao", authorHandle: "demo_tonkhao", text: "กดเสียงตึ่งโป๊ะให้หน่อยครับ XD"),
            UnifiedChatMessage(platform: .youtube, authorName: "demo_natt", authorHandle: "demo_natt", text: "ชอบแชทลอยแบบโปร่งใส อ่านง่ายมาก 555555")
        ]

        for backdrop in ChatOverlayBackdrop.allCases {
            for pos in ChatOverlayPosition.allCases {
                for style in ChatUsernameStyle.allCases {
                    let config = LiveChatOverlayConfig(
                        isVisible: true,
                        position: pos,
                        backdrop: backdrop,
                        usernameStyle: style,
                        maxMessages: 7,
                        fontSize: 28,
                        showBadges: true,
                        showAtPrefix: true
                    )
                    let landscapeImg = renderer.renderLiveChatOverlay(messages: messages, config: config, canvasSize: CGSize(width: 1920, height: 1080))
                    #expect(landscapeImg != nil)
                    #expect(landscapeImg!.extent.width > 300)
                    #expect(landscapeImg!.extent.height > 100)

                    let portraitImg = renderer.renderLiveChatOverlay(messages: messages, config: config, canvasSize: CGSize(width: 1080, height: 1920))
                    #expect(portraitImg != nil)
                    #expect(portraitImg!.extent.width > 300)
                }
            }
        }
    }

    @Test("OverlayRenderer renders all reaction burst kinds and overlays safely from background threads")
    func testOverlayRendererBackgroundThreadSafety() async {
        let renderer = OverlayRenderer()
        let canvas = CGSize(width: 1280, height: 720)
        let reactions = ReactionEffectKind.allCases.enumerated().map { idx, kind in
            ActiveReactionBurst(kind: kind, startedAt: Double(idx) * 0.1, duration: 2.6)
        }

        await withTaskGroup(of: Bool.self) { group in
            for step in 0..<20 {
                group.addTask {
                    let t = Double(step) * 0.12
                    let img = renderer.renderReactions(reactions, canvasSize: canvas, now: t)
                    return img != nil && img!.extent.width >= 1280
                }
            }
            var count = 0
            for await ok in group {
                #expect(ok)
                count += 1
            }
            #expect(count == 20)
        }
    }

    @Test("MultiTrackRecorder writes Master MOV, Isolated Video, Uncompressed WAV stems, and handles Pause/Resume")
    func testMultiTrackRecorderPauseResume() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamRangerRecorderTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let compositor = try MetalCompositor()
        let recorder = MultiTrackRecorder()
        let host = Participant(displayName: "Host Cam", kind: .localCamera, placement: .onStage)
        let snapshot = CompositorSnapshot(orientation: .landscape, resolution: .hd1080, layout: .solo, participants: [host])

        let config = RecordingConfig(
            resolution: .hd1080,
            codec: .h264,
            recordSeparateVideoTracks: true,
            recordUncompressedAudioStems: true,
            outputDirectoryPath: tmpDir.path
        )

        _ = try recorder.start(config: config, orientation: .landscape, participants: [host])

        let audioFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let audioBuf = SoundboardSynthesizer().synthesize(.ding, format: audioFormat)!

        // Record 10 frames (0.0s .. 0.30s)
        for i in 0..<10 {
            let t = Double(i) / 30.0
            let rendered = compositor.renderFrame(snapshot: snapshot, frames: [:], at: t)!
            let pts = CMTime(seconds: t, preferredTimescale: 90_000)
            recorder.appendProgramVideo(rendered.pixelBuffer, pts: pts)
            recorder.appendIsolatedVideo(participantID: host.id, pixelBuffer: rendered.pixelBuffer, pts: pts)
        }
        recorder.appendAudioStem(name: "Master", buffer: audioBuf)
        recorder.appendAudioStem(name: "Host Mic", buffer: audioBuf)

        // Pause for 2.0 simulated seconds
        recorder.pause()
        let pausedFrame = compositor.renderFrame(snapshot: snapshot, frames: [:], at: 1.0)!
        recorder.appendProgramVideo(pausedFrame.pixelBuffer, pts: CMTime(seconds: 1.0, preferredTimescale: 90_000))

        // Resume at t = 2.5s and record 10 more frames
        recorder.resume()
        for i in 0..<10 {
            let t = 2.5 + Double(i) / 30.0
            let rendered = compositor.renderFrame(snapshot: snapshot, frames: [:], at: t)!
            let pts = CMTime(seconds: t, preferredTimescale: 90_000)
            recorder.appendProgramVideo(rendered.pixelBuffer, pts: pts)
            recorder.appendIsolatedVideo(participantID: host.id, pixelBuffer: rendered.pixelBuffer, pts: pts)
        }

        let manifest = await recorder.stop()
        #expect(manifest != nil)
        #expect(FileManager.default.fileExists(atPath: manifest!.masterVideoPath))
        #expect(manifest!.isolatedVideoPaths.count == 1)
        #expect(manifest!.isolatedAudioPaths["Master"] != nil)
        #expect(manifest!.isolatedAudioPaths["Host_Mic"] != nil)
        // Because the 2.2s pause gap was subtracted, recorded duration should be ~0.6s, NOT ~2.8s
        #expect(manifest!.durationSeconds < 1.2)

        let asset = AVURLAsset(url: URL(fileURLWithPath: manifest!.masterVideoPath))
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        #expect(videoTracks.count == 1)
        #expect(audioTracks.count == 1)
        let audioRange = try await audioTracks[0].load(.timeRange)
        #expect(audioRange.duration.seconds > 0.1)
    }
}
