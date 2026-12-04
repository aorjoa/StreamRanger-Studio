import AppKit
import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import Observation
@preconcurrency import ScreenCaptureKit
import StreamRangerAI
import StreamRangerCore
import StreamRangerMedia
import StreamRangerStreaming

@MainActor
@Observable
final class StudioViewModel {
    // Workspace & Studios
    var document = StudioWorkspaceDocument()
    var activeStudioID: UUID?

    // Stage & Greenroom Participants (up to 10 on stage)
    var participants: [Participant] = []
    var selectedParticipantID: UUID?
    var availableCameras: [CameraDeviceInfo] = []
    var selectedCameraID: String?
    var availableScreenTargets: [ShareableTargetInfo] = []
    var hasScreenRecordingPermission: Bool = ScreenCaptureSource.hasScreenRecordingPermission
    var activeScreenShareParticipantID: UUID?
    var activeMediaParticipantID: UUID?

    // Live Engagement
    var chatMessages: [UnifiedChatMessage] = []
    var isSimulatedChatActive = false
    var pinnedComment: UnifiedChatMessage?
    var liveChatOverlay = LiveChatOverlayConfig()
    var activePoll: LivePoll = LivePoll(
        question: "Which StreamRanger feature should we demo next?",
        options: [
            PollOption(label: "9:16 Vertical Live Mode", votes: 12),
            PollOption(label: "Voice FX & Soundboard", votes: 18),
            PollOption(label: "Local 4K Multi-Track", votes: 9)
        ],
        isVisibleOnStage: false
    )
    var qrCode = QRCodeOverlay(
        urlString: "https://streamranger.app/join/studio-live",
        caption: "Join Backstage",
        placement: .topLeft,
        isVisible: false
    )

    // Audio & Vibe Controls
    var activeVoiceFX: VoiceFXPreset = .clean
    var isMicMuted = false
    var micGain: Float = 1.0
    var soundboardVolume: Float = 0.85
    var autoDuckingEnabled = true
    var monitoringEnabled = true
    var monitoringVolume: Float = 0.85
    var audioMeters = AudioMeterSnapshot()

    // Multistreaming
    var destinationTelemetry: [UUID: DestinationTelemetry] = [:]
    var streamKeyDrafts: [UUID: String] = [:]
    var lastStatusMessage: String = "Studio ready — Apple Silicon Metal compositor active"

    // Recording (Offline Record-Only + Companion Multi-Track)
    var recordingConfig = RecordingConfig()
    var recordingState: RecordingLifecycleState = .idle
    var recordingElapsedSeconds: Double = 0
    var recordedSessions: [RecordedSessionManifest] = []

    // On-Device AI Backgrounds & Clips
    var aiBackgroundPrompt: String = "Warm minimalist podcast studio with acoustic wood panels and soft coral rim light"
    var aiBackgroundStyle: AIBackgroundStyleChoice = .illustration
    var isGeneratingAIBackground = false
    var generatedAIClips: [AIClipCandidate] = []
    var isAnalyzingAIClips = false

    // Teleprompter State
    var isTeleprompterScrolling = false
    var teleprompterOffset: CGFloat = 0

    // Engines
    let repository = StudioRepository()
    let secretStore: SecretStoreProtocol = AppStorageSecretStore()
    let compositor: MetalCompositor?
    let previewCoordinator: MetalPreviewCoordinator?
    let cameraSource = CameraCaptureSource()
    let screenSource = ScreenCaptureSource()
    let mediaClipSource = MediaClipSource()
    let audioEngine = StudioAudioEngine()
    let recorder = MultiTrackRecorder()
    let multistreamEngine = MultistreamEngine()
    let chatService = UnifiedChatService()
    let aiBackgroundGenerator = AIBackgroundGenerator()
    let aiClipEngine = AIClipEngine()

    private var simulatedChatAdapterID: UUID?
    private var recordingTimer: Timer?
    private var hostParticipantID = UUID()

    init() {
        if let comp = try? MetalCompositor() {
            self.compositor = comp
            self.previewCoordinator = MetalPreviewCoordinator(device: comp.metalDevice, ciContext: comp.ciContext)
        } else {
            self.compositor = nil
            self.previewCoordinator = nil
        }

        bootstrapStarterParticipants()
        wireMediaPipelines()

        Task {
            await loadWorkspace()
            await refreshDevices()
        }
    }

    // MARK: - Active Studio / Scene Computed Accessors

    var activeStudioIndex: Int? {
        guard let id = activeStudioID else { return document.studios.indices.first }
        return document.studios.firstIndex(where: { $0.id == id }) ?? document.studios.indices.first
    }

    var activeStudio: Studio {
        get {
            if let idx = activeStudioIndex {
                return document.studios[idx]
            }
            return Studio(name: "Default Studio")
        }
        set {
            if let idx = activeStudioIndex {
                var updated = newValue
                updated.updatedAt = Date()
                document.studios[idx] = updated
                syncCompositorSnapshot()
                persistWorkspaceAsync()
            }
        }
    }

    var activeScene: StudioScene? {
        activeStudio.activeScene
    }

    var activeBanner: BannerItem? {
        guard let bannerID = activeScene?.activeBannerID else { return nil }
        return activeStudio.branding.banners.first { $0.id == bannerID }
    }

    var activeOverlay: OverlayItem? {
        guard let overlayID = activeScene?.activeOverlayID else { return nil }
        return activeStudio.branding.overlays.first { $0.id == overlayID }
    }

    var selectedParticipant: Participant? {
        get {
            participants.first(where: { $0.id == selectedParticipantID }) ?? participants.first
        }
        set {
            guard let newValue, let idx = participants.firstIndex(where: { $0.id == newValue.id }) else { return }
            participants[idx] = newValue
            syncCompositorSnapshot()
        }
    }

    var onStageParticipants: [Participant] {
        participants.filter { $0.placement == .onStage }
    }

    var greenroomParticipants: [Participant] {
        participants.filter { $0.placement == .greenroom }
    }

    var isAnyDestinationLive: Bool {
        destinationTelemetry.values.contains { $0.state == .live || $0.state == .connecting }
    }

    var inviteLinkURLString: String {
        let code = activeStudio.id.uuidString.prefix(8).lowercased()
        return "https://join.streamranger.app/r/\(code)"
    }

    // MARK: - Initialization & Pipeline Wiring

    private func bootstrapStarterParticipants() {
        let host = Participant(
            id: hostParticipantID,
            displayName: "You (Host)",
            roleLabel: "Host Camera",
            kind: .localCamera,
            placement: .onStage,
            accentHex: "#FF5A36"
        )
        let guest1 = Participant(
            displayName: "Maya Lin",
            roleLabel: "Remote Guest",
            kind: .virtualDemo,
            placement: .greenroom,
            accentHex: "#3B82F6"
        )
        let guest2 = Participant(
            displayName: "Jordan Vance",
            roleLabel: "Co-Host",
            kind: .virtualDemo,
            placement: .greenroom,
            accentHex: "#10B981"
        )
        participants = [host, guest1, guest2]
        selectedParticipantID = host.id
    }

    private func wireMediaPipelines() {
        guard let compositor else { return }

        // 1. Compositor frame consumer -> Metal preview, MultiTrackRecorder, MultistreamEngine
        let preview = previewCoordinator
        let rec = recorder
        let multi = multistreamEngine

        _ = compositor.addFrameConsumer { pixelBuffer, pts, ciImage in
            preview?.updateImage(ciImage)
            rec.appendProgramVideo(pixelBuffer, pts: pts)
            multi.submitVideoFrame(pixelBuffer, pts: pts)
        }

        // 2. Raw per-participant tracks -> Isolated multi-track recorder
        _ = compositor.addRawTrackConsumer { participantID, pixelBuffer, pts in
            rec.appendIsolatedVideo(participantID: participantID, pixelBuffer: pixelBuffer, pts: pts)
        }

        // 3. AudioEngine taps -> Multistream AAC + Uncompressed WAV stems + UI VU meters
        _ = audioEngine.addMasterTapConsumer { buffer, _ in
            multi.submitAudioBuffer(buffer)
            rec.appendAudioStem(name: "Master", buffer: buffer)
        }
        _ = audioEngine.addMicTapConsumer { buffer, _ in
            rec.appendAudioStem(name: "Host_Mic", buffer: buffer)
        }
        _ = audioEngine.addSoundboardTapConsumer { buffer, _ in
            rec.appendAudioStem(name: "Soundboard_SFX", buffer: buffer)
        }
        audioEngine.setMeterHandler { [weak self] meters in
            Task { @MainActor [weak self] in
                self?.audioMeters = meters
            }
        }

        // 4. Multistream telemetry & Unified Chat observers
        Task {
            await multistreamEngine.setTelemetryObserver { [weak self] map in
                Task { @MainActor [weak self] in
                    self?.destinationTelemetry = map
                }
            }
            await chatService.setObserver { [weak self] messages in
                Task { @MainActor [weak self] in
                    self?.chatMessages = messages
                    self?.syncCompositorSnapshot()
                }
            }
        }

        compositor.start(fps: 30.0)
        // Start soundboard audio immediately without mic so the window opens cleanly,
        // then attach microphone asynchronously once TCC permission is confirmed.
        try? audioEngine.start(enableMicrophone: false)
    }

    func loadWorkspace() async {
        do {
            var loaded = try await repository.loadOrCreateDefault()
            let nakhomPads = Self.loadInstalledNakhomPack()

            // Automatically merge any newly added built-in & installed Nakhom pads into existing studios
            for idx in loaded.studios.indices {
                let existingSynths = Set(loaded.studios[idx].soundboard.compactMap(\.builtInSynth))
                for defaultPad in SoundEffectItem.builtInDefaults {
                    if let synth = defaultPad.builtInSynth, !existingSynths.contains(synth) {
                        loaded.studios[idx].soundboard.append(defaultPad)
                    }
                }

                // Seed starter favorites when upgrading a pre-favorites workspace
                if !loaded.studios[idx].soundboard.contains(where: \.isFavorite) {
                    for sIdx in loaded.studios[idx].soundboard.indices {
                        if let synth = loaded.studios[idx].soundboard[sIdx].builtInSynth,
                           SoundEffectItem.defaultFavoriteSynths.contains(synth) {
                            loaded.studios[idx].soundboard[sIdx].isFavorite = true
                        }
                    }
                }

                // Remove stale Nakhom pads whose old MP3 files were deleted/replaced
                loaded.studios[idx].soundboard.removeAll { item in
                    guard item.category == .nakhom, let path = item.filePath else { return false }
                    return !FileManager.default.fileExists(atPath: path)
                }

                // Merge installed Nakhom sound pack clips (preserving user renames & favorites)
                let existingPaths = Set(loaded.studios[idx].soundboard.compactMap(\.filePath).map { $0.precomposedStringWithCanonicalMapping })
                for pad in nakhomPads {
                    if let path = pad.filePath, !existingPaths.contains(path.precomposedStringWithCanonicalMapping) {
                        loaded.studios[idx].soundboard.append(pad)
                    }
                }
            }
            document = loaded
            activeStudioID = loaded.activeStudioID ?? loaded.studios.first?.id

            for studio in loaded.studios {
                for dest in studio.destinations {
                    if let key = try? secretStore.loadSecret(forKey: dest.streamKeyIdentifier) {
                        streamKeyDrafts[dest.id] = key
                    }
                }
            }
            syncCompositorSnapshot()
            // Prewarm built-in & favorite pads (large MP3 packs load on-demand off main thread)
            let prewarmTargets = activeStudio.soundboard.filter { $0.builtInSynth != nil || $0.isFavorite }
            audioEngine.prewarmSoundboard(prewarmTargets)
        } catch {
            lastStatusMessage = "Workspace load warning: \(error.localizedDescription)"
        }
    }

    func refreshDevices() async {
        // Request Microphone access and upgrade StudioAudioEngine with live mic + Voice FX
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        let micGranted: Bool
        if micStatus == .authorized {
            micGranted = true
        } else if micStatus == .notDetermined {
            micGranted = await AVCaptureDevice.requestAccess(for: .audio)
        } else {
            micGranted = false
        }
        if micGranted {
            do {
                try audioEngine.start(enableMicrophone: true)
                audioEngine.prewarmSoundboard(activeStudio.soundboard.filter { $0.builtInSynth != nil || $0.isFavorite })
            } catch {
                try? audioEngine.start(enableMicrophone: false)
                audioEngine.prewarmSoundboard(activeStudio.soundboard.filter { $0.builtInSynth != nil || $0.isFavorite })
                lastStatusMessage = "Audio running in soundboard-only mode (\(error.localizedDescription))"
            }
        }

        // Request Camera access before starting AVCaptureSession
        let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let camGranted: Bool
        if camStatus == .authorized {
            camGranted = true
        } else if camStatus == .notDetermined {
            camGranted = await AVCaptureDevice.requestAccess(for: .video)
        } else {
            camGranted = false
        }

        availableCameras = CameraCaptureSource.availableDevices()
        if selectedCameraID == nil {
            selectedCameraID = availableCameras.first?.id
        }
        if camGranted, let camID = selectedCameraID {
            startHostCamera(deviceID: camID)
        }
        await refreshScreenTargets()
    }

    func refreshScreenTargets() async {
        hasScreenRecordingPermission = ScreenCaptureSource.hasScreenRecordingPermission
        if let targets = try? await ScreenCaptureSource.availableTargets() {
            availableScreenTargets = targets
            if !targets.isEmpty {
                hasScreenRecordingPermission = true
            }
        }
    }

    func requestScreenRecordingPermission() {
        let granted = ScreenCaptureSource.requestScreenRecordingPermission()
        hasScreenRecordingPermission = granted
        if !granted {
            openScreenRecordingSettings()
        }
        Task { await refreshScreenTargets() }
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func presentNativeScreenPicker() {
        screenSource.presentSystemPicker(
            onFilterPicked: { [weak self] filter in
                Task { @MainActor [weak self] in
                    self?.startScreenShare(filter: filter)
                }
            },
            onCancelled: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.lastStatusMessage = "Screen share picker dismissed"
                }
            },
            onError: { [weak self] error in
                Task { @MainActor [weak self] in
                    self?.lastStatusMessage = "Screen picker error: \(error.localizedDescription)"
                }
            }
        )
    }

    func startHostCamera(deviceID: String?) {
        selectedCameraID = deviceID
        let hostID = hostParticipantID
        let comp = compositor
        do {
            try cameraSource.start(deviceID: deviceID) { pixelBuffer, pts in
                comp?.submitFrame(pixelBuffer, for: hostID, pts: pts)
            }
            lastStatusMessage = "Camera connected"
        } catch {
            lastStatusMessage = "Camera preview in virtual mode (\(error.localizedDescription))"
        }
    }

    // MARK: - Studio, Orientation, Scene Folders & Layouts

    func selectStudio(_ id: UUID) {
        activeStudioID = id
        document.activeStudioID = id
        syncCompositorSnapshot()
        persistWorkspaceAsync()
    }

    func createStudio(name: String, orientation: CanvasOrientation) {
        let scene = StudioScene(name: "Main Scene", layout: .solo)
        let folder = SceneFolder(name: "Default Folder", scenes: [scene])
        let studio = Studio(
            name: name.isEmpty ? "New Studio" : name,
            orientation: orientation,
            sceneFolders: [folder],
            activeSceneID: scene.id,
            destinations: [
                StreamDestination(name: "YouTube Live", platform: .youtube),
                StreamDestination(name: "Custom RTMP", platform: .customRTMP)
            ]
        )
        document.studios.append(studio)
        selectStudio(studio.id)
    }

    func setOrientation(_ orientation: CanvasOrientation) {
        var studio = activeStudio
        studio.orientation = orientation
        activeStudio = studio
        let size = orientation.pixelSize(for: studio.resolution)
        Task {
            await multistreamEngine.configureEncoding(size: size, fps: 30, videoBitrateKbps: 6000)
        }
        lastStatusMessage = "Switched canvas to \(orientation.displayName)"
    }

    func setLayout(_ template: LayoutTemplate) {
        updateActiveScene { $0.layout = template }
    }

    func selectScene(_ sceneID: UUID) {
        var studio = activeStudio
        studio.activeSceneID = sceneID
        activeStudio = studio
    }

    func addSceneFolder(name: String) {
        var studio = activeStudio
        let scene = StudioScene(name: "Scene 1", layout: .solo)
        studio.sceneFolders.append(SceneFolder(name: name.isEmpty ? "New Folder" : name, scenes: [scene]))
        activeStudio = studio
    }

    func addScene(to folderID: UUID, name: String) {
        var studio = activeStudio
        guard let idx = studio.sceneFolders.firstIndex(where: { $0.id == folderID }) else { return }
        let scene = StudioScene(name: name.isEmpty ? "New Scene" : name, layout: activeScene?.layout ?? .solo)
        studio.sceneFolders[idx].scenes.append(scene)
        studio.activeSceneID = scene.id
        activeStudio = studio
    }

    private func updateActiveScene(_ mutate: (inout StudioScene) -> Void) {
        var studio = activeStudio
        let targetID = studio.activeSceneID ?? studio.allScenes.first?.id
        for fIdx in studio.sceneFolders.indices {
            if let sIdx = studio.sceneFolders[fIdx].scenes.firstIndex(where: { $0.id == targetID }) {
                mutate(&studio.sceneFolders[fIdx].scenes[sIdx])
                activeStudio = studio
                return
            }
        }
    }

    // MARK: - Greenroom, Stage (Up to 10) & Screen/Media Sources

    func toggleStagePlacement(for participantID: UUID) {
        guard let idx = participants.firstIndex(where: { $0.id == participantID }) else { return }
        if participants[idx].placement == .greenroom {
            guard onStageParticipants.count < Participant.maxOnStageCount else {
                lastStatusMessage = "Stage is full (max \(Participant.maxOnStageCount) on screen at once)"
                return
            }
            participants[idx].placement = .onStage
            autoAdaptLayoutForStageCount()
        } else {
            participants[idx].placement = .greenroom
        }
        syncCompositorSnapshot()
    }

    func toggleParticipantMute(_ participantID: UUID) {
        guard let idx = participants.firstIndex(where: { $0.id == participantID }) else { return }
        participants[idx].isMuted.toggle()
        if participantID == hostParticipantID {
            isMicMuted = participants[idx].isMuted
            audioEngine.setMicMuted(isMicMuted)
        }
        syncCompositorSnapshot()
    }

    func toggleParticipantVideo(_ participantID: UUID) {
        guard let idx = participants.firstIndex(where: { $0.id == participantID }) else { return }
        participants[idx].isVideoHidden.toggle()
        syncCompositorSnapshot()
    }

    func addDemoGuestToGreenroom() {
        let palette = ["#8B5CF6", "#EC4899", "#F59E0B", "#06B6D4", "#22C55E", "#6366F1", "#E11D48"]
        let names = ["Samira Patel", "Liam O'Connor", "Chloe Kim", "Marcus Brooks", "Nina Alvarez", "Kenji Sato", "Tessa Grant", "Noah Reid"]
        let count = participants.count
        let guest = Participant(
            displayName: names[count % names.count],
            roleLabel: "Remote Guest #\(count)",
            kind: .virtualDemo,
            placement: .greenroom,
            accentHex: palette[count % palette.count]
        )
        participants.append(guest)
        lastStatusMessage = "\(guest.displayName) joined the Greenroom"
        syncCompositorSnapshot()
    }

    func copyGuestInviteLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(inviteLinkURLString, forType: .string)
        lastStatusMessage = "Guest invite link copied: \(inviteLinkURLString)"
    }

    func startScreenShare(filter: SCContentFilter) {
        let shareID = ensureScreenShareParticipant(title: "Shared Screen")
        let comp = compositor
        Task {
            do {
                try await screenSource.start(filter: filter, captureAudio: true) { buffer, pts in
                    comp?.submitFrame(buffer, for: shareID, pts: pts)
                }
                lastStatusMessage = "Sharing screen via macOS Picker"
                syncCompositorSnapshot()
            } catch {
                lastStatusMessage = "Screen share error: \(error.localizedDescription)"
            }
        }
    }

    func startScreenShare(target: ShareableTargetInfo) {
        let shareID = ensureScreenShareParticipant(title: target.title)
        let comp = compositor
        Task {
            do {
                try await screenSource.start(target: target, captureAudio: true) { buffer, pts in
                    comp?.submitFrame(buffer, for: shareID, pts: pts)
                }
                lastStatusMessage = "Sharing screen: \(target.title)"
                syncCompositorSnapshot()
            } catch {
                lastStatusMessage = "Screen share error: \(error.localizedDescription)"
            }
        }
    }

    private func ensureScreenShareParticipant(title: String) -> UUID {
        let shareID: UUID
        if let existingID = activeScreenShareParticipantID {
            shareID = existingID
            if let idx = participants.firstIndex(where: { $0.id == existingID }) {
                participants[idx].displayName = title
            }
        } else {
            let p = Participant(
                displayName: title,
                roleLabel: "Screen Share",
                kind: .screenShare,
                placement: .onStage,
                accentHex: "#06B6D4"
            )
            participants.append(p)
            shareID = p.id
            activeScreenShareParticipantID = shareID
        }

        if activeScene?.layout == .solo {
            setLayout(.screenWithHost)
        }
        syncCompositorSnapshot()
        return shareID
    }

    func stopScreenShare() {
        Task {
            await screenSource.stop()
            if let shareID = activeScreenShareParticipantID {
                compositor?.clearFrame(for: shareID)
                participants.removeAll { $0.id == shareID }
                activeScreenShareParticipantID = nil
                syncCompositorSnapshot()
                lastStatusMessage = "Screen share stopped"
            }
        }
    }

    func playMediaClip(url: URL, title: String) {
        let clipID: UUID
        if let existing = activeMediaParticipantID {
            clipID = existing
        } else {
            let p = Participant(
                displayName: title,
                roleLabel: "Media Clip",
                kind: .mediaClip,
                placement: .onStage,
                accentHex: "#F59E0B"
            )
            participants.append(p)
            clipID = p.id
            activeMediaParticipantID = clipID
        }
        mediaClipSource.play(url: url, loop: false)
        compositor?.attachMediaClip(mediaClipSource, participantID: clipID)
        setLayout(.screenWithHost)
        syncCompositorSnapshot()
        lastStatusMessage = "Playing media clip: \(title)"
    }

    func stopMediaClip() {
        mediaClipSource.stop()
        if let clipID = activeMediaParticipantID {
            compositor?.clearFrame(for: clipID)
            participants.removeAll { $0.id == clipID }
            activeMediaParticipantID = nil
            syncCompositorSnapshot()
        }
    }

    private func autoAdaptLayoutForStageCount() {
        let count = onStageParticipants.count
        if count == 2 && activeScene?.layout == .solo {
            setLayout(.sideBySide)
        } else if count >= 3 && (activeScene?.layout == .solo || activeScene?.layout == .sideBySide) {
            setLayout(.grid)
        }
    }

    // MARK: - Branding, Banners, Overlays & On-Device AI Backgrounds

    func toggleBanner(_ bannerID: UUID) {
        updateActiveScene { scene in
            scene.activeBannerID = (scene.activeBannerID == bannerID) ? nil : bannerID
        }
    }

    func addBanner(title: String, subtitle: String, style: BannerStyle) {
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var studio = activeStudio
        let banner = BannerItem(title: title, subtitle: subtitle, style: style)
        studio.branding.banners.append(banner)
        activeStudio = studio
        toggleBanner(banner.id)
    }

    func setLogoFile(_ url: URL) {
        var studio = activeStudio
        studio.branding.logo = LogoConfig(filePath: url.path)
        activeStudio = studio
    }

    func addOverlayFile(_ url: URL) {
        var studio = activeStudio
        let item = OverlayItem(name: url.deletingPathExtension().lastPathComponent, filePath: url.path)
        studio.branding.overlays.append(item)
        activeStudio = studio
        updateActiveScene { $0.activeOverlayID = item.id }
    }

    func toggleOverlay(_ overlayID: UUID) {
        updateActiveScene { scene in
            scene.activeOverlayID = (scene.activeOverlayID == overlayID) ? nil : overlayID
        }
    }

    func applyVirtualBackground(_ mode: VirtualBackgroundMode) {
        guard var target = selectedParticipant else { return }
        target.virtualBackground = mode
        selectedParticipant = target
    }

    func generateAIBackground() {
        let prompt = aiBackgroundPrompt
        let style = aiBackgroundStyle
        isGeneratingAIBackground = true
        lastStatusMessage = "Generating on-device AI studio backdrop…"

        Task {
            defer { isGeneratingAIBackground = false }
            do {
                let asset = try await aiBackgroundGenerator.generateBackdrop(prompt: prompt, style: style)
                var studio = activeStudio
                studio.branding.virtualBackgrounds.insert(asset, at: 0)
                activeStudio = studio
                applyVirtualBackground(.imageFile(path: asset.filePath, prompt: asset.prompt))
                lastStatusMessage = "Applied AI backdrop: \(asset.name)"
            } catch {
                lastStatusMessage = "AI backdrop error: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Filters, Reactions, Voice FX & Soundboard ("Vibrant the Call")

    func setFilterPreset(_ preset: VideoFilterPreset) {
        guard var target = selectedParticipant else { return }
        target.filterSettings.preset = preset
        selectedParticipant = target
    }

    func setCuteAccessory(_ accessory: CuteAccessoryKind) {
        guard var target = selectedParticipant else { return }
        target.filterSettings.cuteAccessory = accessory
        selectedParticipant = target
        lastStatusMessage = accessory == .none
            ? "Cute AR accessory cleared"
            : "Applied \(accessory.emoji) \(accessory.displayName) to \(target.displayName)"
    }

    func setCuteCameraFrame(_ frame: CuteCameraFrame) {
        guard var target = selectedParticipant else { return }
        target.filterSettings.cuteFrame = frame
        selectedParticipant = target
        lastStatusMessage = frame == .none
            ? "Camera frame cleared"
            : "Applied \(frame.emoji) \(frame.displayName) camera frame"
    }

    func applyOneClickCuteMode() {
        guard var target = selectedParticipant else { return }
        target.filterSettings.preset = .peachGlow
        target.filterSettings.beautySmoothness = 0.48
        target.filterSettings.rosyBlush = 0.55
        target.filterSettings.brightness = 0.04
        target.filterSettings.cuteAccessory = .catEars
        target.filterSettings.cuteFrame = .sakuraPetals
        selectedParticipant = target
        triggerReaction(.heartFloat)
        lastStatusMessage = "✨ เปิดโหมดมุ้งมิ้งเรียบร้อย! (Peach Glow + แก้มชมพู + หูแมว + ซากุระ)"
    }

    func resetCuteMode() {
        guard var target = selectedParticipant else { return }
        target.filterSettings = VideoFilterSettings()
        selectedParticipant = target
        lastStatusMessage = "Reset camera filters to Natural"
    }

    func triggerReaction(_ kind: ReactionEffectKind) {
        compositor?.triggerReaction(kind)
    }

    func selectVoiceFX(_ preset: VoiceFXPreset) {
        activeVoiceFX = preset
        audioEngine.applyVoiceFX(preset)
        lastStatusMessage = "Voice FX: \(preset.displayName)"
    }

    func updateAudioSettings() {
        audioEngine.setMicMuted(isMicMuted)
        audioEngine.setMicGain(micGain)
        audioEngine.setSoundboardVolume(soundboardVolume)
        audioEngine.setAutoDucking(autoDuckingEnabled)
        audioEngine.setMonitoringVolume(monitoringVolume)
        audioEngine.setMonitoringEnabled(monitoringEnabled)
    }

    func toggleSpeakerMonitoring() {
        monitoringEnabled.toggle()
        updateAudioSettings()
        lastStatusMessage = monitoringEnabled ? "Speaker output on (\(Int(monitoringVolume * 100))%)" : "Speaker muted"
    }

    func triggerSoundEffect(_ item: SoundEffectItem) {
        audioEngine.triggerSoundEffect(item)
        if item.builtInSynth == .applause || item.builtInSynth == .taDa {
            triggerReaction(.confetti)
        } else if item.builtInSynth == .airhorn {
            triggerReaction(.fireBurst)
        } else if item.builtInSynth == .popChime {
            triggerReaction(.applauseSpark)
        }
    }

    func stopAllSoundEffects() {
        audioEngine.stopAllSoundEffects()
        lastStatusMessage = "Stopped active sound effects"
    }

    func toggleFavoriteSoundEffect(id: UUID) {
        var studio = activeStudio
        guard let idx = studio.soundboard.firstIndex(where: { $0.id == id }) else { return }
        studio.soundboard[idx].isFavorite.toggle()
        let item = studio.soundboard[idx]
        activeStudio = studio
        if item.isFavorite {
            audioEngine.prewarmSoundboard([item])
        }
        lastStatusMessage = item.isFavorite ? "Added '\(item.name)' to Favorites ★" : "Removed '\(item.name)' from Favorites"
    }

    func renameSoundEffect(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var studio = activeStudio
        guard let idx = studio.soundboard.firstIndex(where: { $0.id == id }) else { return }
        studio.soundboard[idx].name = trimmed
        activeStudio = studio
        lastStatusMessage = "Renamed sound pad to '\(trimmed)'"
    }

    func importCustomSoundEffect(url: URL) {
        var studio = activeStudio
        let name = url.deletingPathExtension().lastPathComponent
        let item = SoundEffectItem(
            name: name,
            emoji: "🎵",
            colorHex: "#6366F1",
            filePath: url.path,
            isFavorite: true,
            category: .custom
        )
        studio.soundboard.append(item)
        activeStudio = studio
        audioEngine.prewarmSoundboard([item])
        lastStatusMessage = "Added custom sound effect: \(name)"
    }

    func importNakhomPackZip(url: URL) {
        let destDir = Self.nakhomPackDirectory
        lastStatusMessage = "Replacing Nakhom sound pack with \(url.lastPathComponent)…"
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    if FileManager.default.fileExists(atPath: destDir.path) {
                        try FileManager.default.removeItem(at: destDir)
                    }
                    try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

                    // Use Python zipfile so UTF-8 Thai filenames inside the zip never get mangled
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                    proc.arguments = [
                        "-c",
                        """
                        import os, sys, shutil, zipfile
                        zip_path, dst = sys.argv[1], sys.argv[2]
                        with zipfile.ZipFile(zip_path) as z:
                            for info in z.infolist():
                                if info.is_dir(): continue
                                base = os.path.basename(info.filename)
                                if not base: continue
                                with z.open(info) as s, open(os.path.join(dst, base), "wb") as o:
                                    shutil.copyfileobj(s, o)
                        """,
                        url.path,
                        destDir.path
                    ]
                    try proc.run()
                    proc.waitUntilExit()
                    guard proc.terminationStatus == 0 else {
                        throw NSError(domain: "StreamRanger.SoundPack", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to unzip sound pack."])
                    }
                }.value

                let pads = Self.loadInstalledNakhomPack()
                var studio = activeStudio
                studio.soundboard.removeAll { $0.category == .nakhom }
                studio.soundboard.append(contentsOf: pads)
                activeStudio = studio
                lastStatusMessage = "Replaced Nakhom pack (\(pads.count) clips loaded)"
            } catch {
                lastStatusMessage = "Pack import failed: \(error.localizedDescription)"
            }
        }
    }

    private static var nakhomPackDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("StreamRanger", isDirectory: true)
            .appendingPathComponent("SoundPacks", isDirectory: true)
            .appendingPathComponent("Nakhom", isDirectory: true)
    }

    private static func loadInstalledNakhomPack() -> [SoundEffectItem] {
        let dir = nakhomPackDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }

        // Parse optional timestamps.csv for exact durations & clean Thai phrases (NFC-normalized keys)
        var durationsByFile: [String: Double] = [:]
        var phrasesByFile: [String: String] = [:]
        let csvURL = dir.appendingPathComponent("timestamps.csv")
        if let rawCSV = try? String(contentsOf: csvURL, encoding: .utf8) {
            let cleaned = rawCSV.replacingOccurrences(of: "\u{FEFF}", with: "")
            for line in cleaned.components(separatedBy: .newlines).dropFirst() {
                let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedLine.isEmpty else { continue }
                let cols = trimmedLine.components(separatedBy: ",")
                if cols.count >= 4 {
                    let key = cols[0].trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping
                    if let sec = Double(cols[3].trimmingCharacters(in: .whitespaces)) {
                        durationsByFile[key] = sec
                    }
                    if cols.count >= 5 {
                        let phrase = cols.dropFirst(4).joined(separator: ",").trimmingCharacters(in: .whitespaces)
                        if !phrase.isEmpty {
                            phrasesByFile[key] = phrase
                        }
                    }
                }
            }
        }

        let audioExts: Set<String> = ["mp3", "wav", "m4a", "aiff", "caf"]
        let audioFiles = files
            .filter { audioExts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        let palette = ["#F97316", "#EF4444", "#F59E0B", "#EC4899", "#14B8A6", "#8B5CF6"]
        return audioFiles.enumerated().map { idx, fileURL in
            let filenameKey = fileURL.lastPathComponent.precomposedStringWithCanonicalMapping
            let base = fileURL.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping

            let displayName: String
            if let csvPhrase = phrasesByFile[filenameKey], !csvPhrase.isEmpty {
                displayName = csvPhrase
            } else if base.lowercased().hasPrefix("sfx_") {
                let num = base.dropFirst(4)
                displayName = "Nakhom #\(num)"
            } else {
                // Strip leading numeric prefix like "01_" and turn underscores into clean spaces
                let stripped = base.replacingOccurrences(of: #"^\d+_"#, with: "", options: .regularExpression)
                displayName = stripped.replacingOccurrences(of: "_", with: " ")
            }
            return SoundEffectItem(
                name: displayName,
                emoji: "🤣",
                colorHex: palette[idx % palette.count],
                filePath: fileURL.path,
                volume: 0.95,
                isFavorite: false,
                category: .nakhom,
                durationSeconds: durationsByFile[filenameKey]
            )
        }
    }

    func createCustomVoicePad(name: String, phrase: String, style: ComedyVoiceStyle) {
        let trimmedPhrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPhrase.isEmpty else { return }
        let padName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? String(trimmedPhrase.prefix(16))
            : name.trimmingCharacters(in: .whitespacesAndNewlines)

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let sfxDir = appSupport
            .appendingPathComponent("StreamRanger", isDirectory: true)
            .appendingPathComponent("CustomSFX", isDirectory: true)
        let outURL = sfxDir.appendingPathComponent("voice_\(UUID().uuidString.prefix(8)).wav")

        lastStatusMessage = "Generating comedy voice pad '\(padName)'…"
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try SoundboardSynthesizer.generateVoicePadWAV(phrase: trimmedPhrase, style: style, outputURL: outURL)
                }.value

                let palette = ["#F97316", "#EC4899", "#EAB308", "#14B8A6", "#8B5CF6", "#EF4444"]
                let colorHex = palette[abs(padName.hashValue) % palette.count]
                let item = SoundEffectItem(
                    name: padName,
                    emoji: "🗣️",
                    colorHex: colorHex,
                    filePath: outURL.path,
                    volume: 1.0,
                    isFavorite: true,
                    category: .custom
                )
                var studio = activeStudio
                studio.soundboard.append(item)
                activeStudio = studio
                audioEngine.prewarmSoundboard([item])
                audioEngine.triggerSoundEffect(item)
                lastStatusMessage = "Created voice pad: \(padName)"
            } catch {
                lastStatusMessage = "Voice pad failed: \(error.localizedDescription)"
            }
        }
    }

    func removeSoundEffect(id: UUID) {
        var studio = activeStudio
        if let removed = studio.soundboard.first(where: { $0.id == id && $0.builtInSynth == nil }) {
            if let path = removed.filePath, path.contains("StreamRanger/CustomSFX/") {
                try? FileManager.default.removeItem(atPath: path)
            }
            studio.soundboard.removeAll { $0.id == id }
            activeStudio = studio
            lastStatusMessage = "Removed sound pad: \(removed.name)"
        }
    }

    // MARK: - Audience Engagement (Unified Chat, Polls, QR)

    func toggleSimulatedChat() {
        Task {
            if isSimulatedChatActive, let id = simulatedChatAdapterID {
                await chatService.detachAdapter(id: id)
                simulatedChatAdapterID = nil
                isSimulatedChatActive = false
            } else {
                let id = await chatService.attachAdapter(SimulatedChatAdapter())
                simulatedChatAdapterID = id
                isSimulatedChatActive = true
            }
        }
    }

    func sendTestChatMessage(author: String, text: String, platform: ChatPlatform) {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let trimmedAuthor = author.trimmingCharacters(in: .whitespaces)
        let displayAuthor = trimmedAuthor.isEmpty ? "Viewer" : trimmedAuthor
        let msg = UnifiedChatMessage(
            platform: platform,
            authorName: displayAuthor,
            authorHandle: displayAuthor,
            text: text
        )
        Task {
            await chatService.ingest(msg)
        }
    }

    func toggleLiveChatOverlay() {
        liveChatOverlay.isVisible.toggle()
        syncCompositorSnapshot()
        lastStatusMessage = liveChatOverlay.isVisible
            ? "Floating live chat overlay enabled (\(liveChatOverlay.position.displayName))"
            : "Floating live chat overlay hidden"
    }

    func clearLiveChat() {
        Task {
            await chatService.clear()
        }
        pinnedComment = nil
        syncCompositorSnapshot()
    }

    func togglePinComment(_ comment: UnifiedChatMessage) {
        pinnedComment = (pinnedComment?.id == comment.id) ? nil : comment
        syncCompositorSnapshot()
    }

    func voteInPoll(optionID: UUID) {
        guard let idx = activePoll.options.firstIndex(where: { $0.id == optionID }) else { return }
        activePoll.options[idx].votes += 1
        syncCompositorSnapshot()
    }

    func togglePollOnStage() {
        activePoll.isVisibleOnStage.toggle()
        syncCompositorSnapshot()
    }

    func toggleQRCodeOnStage() {
        qrCode.isVisible.toggle()
        syncCompositorSnapshot()
    }

    // MARK: - Multistreaming (Individual Start/Stop + Go Live All)

    func saveStreamKey(_ key: String, for destination: StreamDestination) {
        streamKeyDrafts[destination.id] = key
        try? secretStore.saveSecret(key, forKey: destination.streamKeyIdentifier)
    }

    func updateDestinationURL(_ url: String, for destinationID: UUID) {
        var studio = activeStudio
        guard let idx = studio.destinations.firstIndex(where: { $0.id == destinationID }) else { return }
        studio.destinations[idx].rtmpURL = url
        activeStudio = studio
    }

    func setDestinationEnabledForGoLive(_ enabled: Bool, for destinationID: UUID) {
        var studio = activeStudio
        guard let idx = studio.destinations.firstIndex(where: { $0.id == destinationID }) else { return }
        studio.destinations[idx].isEnabledForGoLive = enabled
        activeStudio = studio
    }

    func removeDestination(_ destinationID: UUID) {
        Task {
            await multistreamEngine.stopDestination(id: destinationID)
        }
        var studio = activeStudio
        studio.destinations.removeAll { $0.id == destinationID }
        activeStudio = studio
    }

    func addDestination(name: String, platform: StreamPlatform, rtmpURL: String, streamKey: String) {
        var studio = activeStudio
        let dest = StreamDestination(name: name.isEmpty ? platform.displayName : name, platform: platform, rtmpURL: rtmpURL.isEmpty ? platform.defaultRTMPURL : rtmpURL)
        studio.destinations.append(dest)
        activeStudio = studio
        if !streamKey.isEmpty {
            saveStreamKey(streamKey, for: dest)
        }
    }

    func toggleDestinationLive(_ destination: StreamDestination) {
        let state = destinationTelemetry[destination.id]?.state ?? .idle
        let size = activeStudio.orientation.pixelSize(for: activeStudio.resolution)
        let audioRate = Int(audioEngine.masterAudioFormat.sampleRate)
        let draft = streamKeyDrafts[destination.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = (try? secretStore.loadSecret(forKey: destination.streamKeyIdentifier))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = (draft?.isEmpty == false ? draft : stored) ?? ""

        Task {
            if state == .live || state == .connecting {
                await multistreamEngine.stopDestination(id: destination.id)
                lastStatusMessage = "Stopped \(destination.name)"
            } else {
                lastStatusMessage = "Connecting to \(destination.name)…"
                await multistreamEngine.configureEncoding(size: size, fps: 30, videoBitrateKbps: 6000, audioSampleRate: audioRate)
                do {
                    try await multistreamEngine.startDestination(destination, streamKey: key)
                    lastStatusMessage = "LIVE on \(destination.name)"
                } catch {
                    lastStatusMessage = "\(destination.name): \(error.localizedDescription)"
                }
            }
        }
    }

    func toggleMasterGoLive() {
        let studio = activeStudio
        let size = studio.orientation.pixelSize(for: studio.resolution)
        let audioRate = Int(audioEngine.masterAudioFormat.sampleRate)
        let drafts = streamKeyDrafts

        Task {
            if isAnyDestinationLive {
                await multistreamEngine.stopAll()
                lastStatusMessage = "Broadcast ended across all destinations"
            } else {
                let enabledCount = studio.destinations.filter(\.isEnabledForGoLive).count
                guard enabledCount > 0 else {
                    lastStatusMessage = "Enable at least one destination in the Live tab before clicking Go Live."
                    return
                }
                lastStatusMessage = "Connecting to \(enabledCount) enabled destination(s)…"
                await multistreamEngine.configureEncoding(size: size, fps: 30, videoBitrateKbps: 6000, audioSampleRate: audioRate)
                let errors = await multistreamEngine.startAllEnabled(
                    destinations: studio.destinations,
                    secretStore: secretStore,
                    streamKeyOverrides: drafts
                )
                if errors.isEmpty {
                    lastStatusMessage = "Broadcast LIVE across all enabled platforms!"
                } else if let firstError = errors.values.first {
                    lastStatusMessage = "Stream error: \(firstError.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Local Multi-Track & Record-Only Recording (Pause / Restart / Stop)

    func startRecording() {
        do {
            _ = try recorder.start(
                config: recordingConfig,
                orientation: activeStudio.orientation,
                participants: participants,
                audioSampleRate: audioEngine.masterAudioFormat.sampleRate
            )
            recordingState = .recording
            recordingElapsedSeconds = 0
            startRecordingTimer()
            lastStatusMessage = "Recording multi-track \(recordingConfig.resolution.displayName) with audio locally"
        } catch {
            lastStatusMessage = "Recording failed: \(error.localizedDescription)"
        }
    }

    func togglePauseRecording() {
        if recordingState == .recording {
            recorder.pause()
            recordingState = .paused
            lastStatusMessage = "Recording paused"
        } else if recordingState == .paused {
            recorder.resume()
            recordingState = .recording
            lastStatusMessage = "Recording resumed"
        }
    }

    func restartRecording() {
        Task {
            do {
                _ = try await recorder.restart(
                    config: recordingConfig,
                    orientation: activeStudio.orientation,
                    participants: participants,
                    audioSampleRate: audioEngine.masterAudioFormat.sampleRate,
                    discardPrevious: false
                )
                recordingState = .recording
                recordingElapsedSeconds = 0
                startRecordingTimer()
                lastStatusMessage = "Recording restarted cleanly (previous take saved)"
            } catch {
                lastStatusMessage = "Restart failed: \(error.localizedDescription)"
            }
        }
    }

    func stopRecording() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        Task {
            if let manifest = await recorder.stop() {
                recordedSessions.insert(manifest, at: 0)
                lastStatusMessage = "Saved recording (\(Int(manifest.durationSeconds))s, \(manifest.isolatedAudioPaths.count) WAV stems)"
            }
            recordingState = .idle
            recordingElapsedSeconds = 0
        }
    }

    func generateDemoAIClips(for session: RecordedSessionManifest) {
        isAnalyzingAIClips = true
        Task {
            defer { isAnalyzingAIClips = false }
            let scriptLines = activeStudio.teleprompterScript.body
                .components(separatedBy: .newlines)
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let segments: [TranscriptSegment] = scriptLines.enumerated().map { idx, line in
                let start = Double(idx) * 22.0
                return TranscriptSegment(startSeconds: start, endSeconds: start + 20.0, text: line)
            }
            generatedAIClips = await aiClipEngine.suggestClips(from: segments, maxClips: 3)
            lastStatusMessage = "Generated \(generatedAIClips.count) on-device AI Clip suggestions for \(URL(fileURLWithPath: session.sessionDirectoryPath).lastPathComponent)"
        }
    }

    // MARK: - Helpers

    func syncCompositorSnapshot() {
        let studio = activeStudio
        let scene = activeScene ?? StudioScene(name: "Default")
        let snapshot = CompositorSnapshot(
            orientation: studio.orientation,
            resolution: studio.resolution,
            layout: scene.layout,
            customSlots: scene.customSlots,
            backgroundColorHex: scene.backgroundColorHex,
            participants: participants,
            branding: studio.branding,
            showLogo: scene.showLogo,
            activeBanner: activeBanner,
            activeOverlay: activeOverlay,
            pinnedComment: pinnedComment,
            liveChatMessages: Array(chatMessages.suffix(max(1, liveChatOverlay.maxMessages))),
            liveChatOverlay: liveChatOverlay,
            activePoll: activePoll,
            qrCode: qrCode
        )
        compositor?.updateSnapshot(snapshot)
    }

    private func startRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.recordingElapsedSeconds = self.recorder.elapsedRecordingSeconds
            }
        }
    }

    private func persistWorkspaceAsync() {
        let docSnapshot = document
        Task {
            try? await repository.save(docSnapshot)
        }
    }
}
