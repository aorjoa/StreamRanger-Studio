import AppKit
import StreamRangerCore
import StreamRangerMedia
import SwiftUI
import UniformTypeIdentifiers

enum InspectorTab: String, CaseIterable, Identifiable {
    case engagement = "Chat"
    case brand = "Brand"
    case vibe = "Vibe"
    case soundboard = "SFX"
    case host = "Host"
    case destinations = "Live"

    var id: String { rawValue }

    var customIcon: StudioCustomIcon {
        switch self {
        case .engagement: return .chat
        case .brand: return .brand
        case .vibe: return .cuteCam
        case .soundboard: return .soundboard
        case .host: return .teleprompter
        case .destinations: return .goLive
        }
    }

    var symbolName: String {
        switch self {
        case .engagement: return "bubble.left.and.text.bubble.right.fill"
        case .brand: return "paintbrush.pointed.fill"
        case .vibe: return "wand.and.stars"
        case .soundboard: return "speaker.wave.3.fill"
        case .host: return "text.viewfinder"
        case .destinations: return "antenna.radiowaves.left.and.right"
        }
    }
}

struct BroadcastStudioView: View {
    @Bindable var vm: StudioViewModel
    var snapshotPreviewImage: NSImage? = nil
    @Environment(\.openWindow) private var openWindow

    @State private var selectedTab: InspectorTab
    @State private var showSidebar = true
    @State private var showNewStudioSheet = false
    @State private var newStudioName = ""
    @State private var newStudioOrientation: CanvasOrientation = .landscape
    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var showScreenPicker = false
    @State private var showSpeakerPopover = false

    init(vm: StudioViewModel, initialTab: InspectorTab = .vibe, snapshotPreviewImage: NSImage? = nil) {
        self.vm = vm
        self.snapshotPreviewImage = snapshotPreviewImage
        self._selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBroadcastBar
            Divider().overlay(StudioTheme.hairline)

            HStack(spacing: 0) {
                if showSidebar {
                    leftStudioSidebar
                        .frame(width: 280)
                    Divider().overlay(StudioTheme.hairline)
                }

                centerStageColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().overlay(StudioTheme.hairline)

                rightInspectorColumn
                    .frame(width: 408)
            }

            Divider().overlay(StudioTheme.hairline)
            bottomStatusBar
        }
        .background(StudioTheme.canvasBg)
        .sheet(isPresented: $showNewStudioSheet) {
            newStudioSheet
        }
        .popover(isPresented: $showScreenPicker) {
            screenSharePickerPopover
        }
        .alert("New Scene Folder", isPresented: $showNewFolderAlert) {
            TextField("Folder Name", text: $newFolderName)
            Button("Create") {
                vm.addSceneFolder(name: newFolderName)
                newFolderName = ""
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        }
    }

    // MARK: - Top Broadcast Control Bar

    private var topBroadcastBar: some View {
        HStack(spacing: 16) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showSidebar.toggle()
                }
            } label: {
                StudioIconView(icon: .sidebarToggle, size: 24)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Toggle Studios & Scenes Sidebar")

            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 42, height: 42)
                    StudioIconView(icon: .goLive, size: 30)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("StreamRanger")
                        .font(StudioTheme.appTitleFont)
                    Text(vm.activeStudio.name)
                        .font(StudioTheme.subtitleFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Divider().frame(height: 28)

            // Large 16:9 / 9:16 Orientation Pill Switch
            HStack(spacing: 4) {
                ForEach(CanvasOrientation.allCases) { orientation in
                    let active = vm.activeStudio.orientation == orientation
                    Button {
                        vm.setOrientation(orientation)
                    } label: {
                        HStack(spacing: 7) {
                            StudioIconView(icon: orientation == .landscape ? .landscape16x9 : .portrait9x16, size: 20)
                            Text(orientation.shortLabel)
                                .font(StudioTheme.buttonFont)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(active ? StudioTheme.coral : Color.clear)
                        .foregroundStyle(active ? .white : .secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .help("Switch live between 16:9 Landscape and 9:16 Portrait")

            Spacer(minLength: 8)

            // Per-Destination Quick Start/Stop Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(vm.activeStudio.destinations) { dest in
                        let tel = vm.destinationTelemetry[dest.id]
                        let isLive = tel?.state == .live
                        let isConnecting = tel?.state == .connecting
                        Button {
                            vm.toggleDestinationLive(dest)
                        } label: {
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(isLive ? StudioTheme.liveGreen : (isConnecting ? StudioTheme.amber : Color.gray.opacity(0.65)))
                                    .frame(width: 9, height: 9)
                                Text(dest.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 13)
                            .frame(height: 38)
                            .background(isLive ? StudioTheme.liveGreen.opacity(0.20) : Color.white.opacity(0.08))
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(isLive ? StudioTheme.liveGreen.opacity(0.6) : Color.white.opacity(0.14), lineWidth: 1.2)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Click to individually start or stop \(dest.name)")
                    }
                }
            }
            .frame(maxWidth: 340)

            // Offline Record-Only / Multi-Track Controls
            recordingControlCluster

            // Master Go Live CTA
            Button {
                vm.toggleMasterGoLive()
            } label: {
                HStack(spacing: 9) {
                    StudioIconView(icon: .goLive, size: 24)
                    Text(vm.isAnyDestinationLive ? "End Live" : "Go Live")
                        .font(StudioTheme.buttonLargeFont)
                }
                .padding(.horizontal, 18)
                .frame(height: 44)
                .background(vm.isAnyDestinationLive ? StudioTheme.liveRed : StudioTheme.coral)
                .foregroundStyle(.white)
                .clipShape(Capsule())
                .shadow(color: (vm.isAnyDestinationLive ? StudioTheme.liveRed : StudioTheme.coral).opacity(0.45), radius: 10, y: 2)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(StudioTheme.chromeBg)
    }

    private var recordingControlCluster: some View {
        HStack(spacing: 8) {
            if vm.recordingState == .idle {
                Button {
                    vm.startRecording()
                } label: {
                    HStack(spacing: 8) {
                        StudioIconView(icon: .record, size: 24)
                        Text("Record")
                            .font(StudioTheme.buttonFont)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 15)
                    .frame(height: 42)
                    .background(Color.white.opacity(0.10))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Start offline record-only or companion 4K multi-track recording")
            } else {
                HStack(spacing: 10) {
                    Circle()
                        .fill(vm.recordingState == .paused ? StudioTheme.amber : StudioTheme.liveRed)
                        .frame(width: 10, height: 10)
                    Text(formatDuration(vm.recordingElapsedSeconds))
                        .font(.system(size: 14, weight: .bold).monospacedDigit())

                    Button {
                        vm.togglePauseRecording()
                    } label: {
                        Image(systemName: vm.recordingState == .paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(vm.recordingState == .paused ? "Resume Recording" : "Pause Recording")

                    Button {
                        vm.restartRecording()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Restart Recording (clean new take)")

                    Button {
                        vm.stopRecording()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(StudioTheme.liveRed)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Stop & Save Multi-Track Session")
                }
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(StudioTheme.liveRed.opacity(0.20))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(StudioTheme.liveRed.opacity(0.55), lineWidth: 1.2))
            }
        }
    }

    // MARK: - Left Sidebar (Studios, Scene Folders, Recordings & AI Clips)

    private var leftStudioSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Reusable Studios
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        StudioSectionHeader(title: "Studios", customIcon: .newStudio)
                        Spacer()
                        Button {
                            showNewStudioSheet = true
                        } label: {
                            HStack(spacing: 5) {
                                StudioIconView(icon: .newStudio, size: 16)
                                Text("New")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(Color.white.opacity(0.10))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(vm.document.studios) { studio in
                        let isSelected = studio.id == vm.activeStudio.id
                        Button {
                            vm.selectStudio(studio.id)
                        } label: {
                            HStack(spacing: 10) {
                                StudioIconView(icon: studio.orientation == .landscape ? .landscape16x9 : .portrait9x16, size: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(studio.name)
                                        .font(StudioTheme.cardTitleFont)
                                        .lineLimit(1)
                                    Text("\(studio.orientation.shortLabel) • \(studio.allScenes.count) scenes")
                                        .font(StudioTheme.subtitleFont)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(isSelected ? StudioTheme.cardElevatedBg : Color.white.opacity(0.03))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(isSelected ? StudioTheme.coral.opacity(0.75) : Color.clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().overlay(StudioTheme.hairline)

                // Scene Folders
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        StudioSectionHeader(title: "Scene Folders", customIcon: .sceneFolder, tint: StudioTheme.amber)
                        Spacer()
                        Button {
                            showNewFolderAlert = true
                        } label: {
                            HStack(spacing: 5) {
                                StudioIconView(icon: .sceneFolder, size: 16)
                                Text("Folder")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(Color.white.opacity(0.10))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(vm.activeStudio.sceneFolders) { folder in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                StudioIconView(icon: .sceneFolder, size: 18)
                                Text(folder.name)
                                    .font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Button {
                                    vm.addScene(to: folder.id, name: "Scene \(folder.scenes.count + 1)")
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Add Scene to \(folder.name)")
                            }
                            .padding(.top, 4)

                            ForEach(folder.scenes) { scene in
                                let isActive = scene.id == vm.activeScene?.id
                                Button {
                                    vm.selectScene(scene.id)
                                } label: {
                                    HStack(spacing: 10) {
                                        StudioIconView(icon: layoutCustomIcon(for: scene.layout), size: 20)
                                        Text(scene.name)
                                            .font(StudioTheme.bodyMediumFont)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 40)
                                    .background(isActive ? StudioTheme.coral.opacity(0.24) : Color.white.opacity(0.04))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(isActive ? StudioTheme.coral : Color.white.opacity(0.06), lineWidth: isActive ? 1.5 : 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .padding(.leading, 8)
                            }
                        }
                    }
                }

                Divider().overlay(StudioTheme.hairline)

                // Local Multi-Track Recordings & On-Device AI Clips
                VStack(alignment: .leading, spacing: 10) {
                    StudioSectionHeader(title: "Recordings & AI Clips", customIcon: .recordings)

                    if vm.recordedSessions.isEmpty {
                        StudioCard(padding: 12) {
                            Text("Tap **Record** above to save 4K Master + isolated video & uncompressed WAV stems locally.")
                                .font(StudioTheme.subtitleFont)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(vm.recordedSessions) { session in
                            StudioCard(padding: 12) {
                                Text(URL(fileURLWithPath: session.sessionDirectoryPath).lastPathComponent)
                                    .font(StudioTheme.bodyMediumFont)
                                    .lineLimit(1)
                                Text("\(Int(session.durationSeconds))s • \(session.isolatedVideoPaths.count) ISO • \(session.isolatedAudioPaths.count) WAV")
                                    .font(StudioTheme.subtitleFont)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 8) {
                                    Button("Finder") {
                                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: session.sessionDirectoryPath)
                                    }
                                    .buttonStyle(StudioSecondaryButtonStyle(minHeight: 34, fullWidth: true))

                                    Button("AI Clips") {
                                        vm.generateDemoAIClips(for: session)
                                    }
                                    .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.coral, minHeight: 34, fullWidth: true))
                                }
                            }
                        }
                    }

                    if !vm.generatedAIClips.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            StudioSectionHeader(title: "AI Clip Picks", systemImage: "sparkles", tint: StudioTheme.amber)
                            ForEach(vm.generatedAIClips) { clip in
                                StudioCard(padding: 10) {
                                    HStack {
                                        Text(clip.title)
                                            .font(StudioTheme.bodyMediumFont)
                                            .lineLimit(2)
                                        Spacer()
                                        Text("\(clip.score)")
                                            .font(StudioTheme.badgeFont)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(StudioTheme.liveGreen.opacity(0.28))
                                            .clipShape(Capsule())
                                    }
                                    Text("\(Int(clip.startSeconds))s–\(Int(clip.endSeconds))s • \(clip.reason)")
                                        .font(StudioTheme.subtitleFont)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(StudioTheme.panelBg)
    }

    // MARK: - Center Stage & Greenroom Dock

    private var centerStageColumn: some View {
        VStack(spacing: 14) {
            // Live Metal Broadcast Canvas
            ZStack(alignment: .topLeading) {
                GeometryReader { geo in
                    let aspect = vm.activeStudio.orientation.aspectRatio
                    let availW = geo.size.width
                    let availH = geo.size.height
                    let fitW = min(availW, availH * aspect)
                    let fitH = fitW / aspect

                    MetalPreviewView(
                        coordinator: vm.previewCoordinator,
                        device: vm.compositor?.metalDevice,
                        snapshotImage: snapshotPreviewImage
                    )
                    .frame(width: max(160, fitW), height: max(160, fitH))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(vm.isAnyDestinationLive ? StudioTheme.liveRed : Color.white.opacity(0.16), lineWidth: 2)
                    )
                    .shadow(color: .black.opacity(0.5), radius: 22, y: 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // Clear, high-contrast status pills
                HStack(spacing: 10) {
                    if vm.isAnyDestinationLive {
                        Label("LIVE", systemImage: "dot.radiowaves.left.and.right")
                            .font(.system(size: 12, weight: .heavy))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(StudioTheme.liveRed)
                            .clipShape(Capsule())
                    }
                    Text("\(vm.activeStudio.orientation.shortLabel) • \(vm.activeStudio.resolution.displayName)")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.72))
                        .clipShape(Capsule())
                    Text("\(vm.onStageParticipants.count) / \(Participant.maxOnStageCount) On Stage")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.72))
                        .clipShape(Capsule())
                }
                .padding(16)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            // Large Layout Switcher + Stage Actions Bar
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LayoutTemplate.allCases.filter { $0 != .custom }) { template in
                            let isSelected = vm.activeScene?.layout == template
                            Button {
                                vm.setLayout(template)
                            } label: {
                                HStack(spacing: 8) {
                                    StudioIconView(icon: layoutCustomIcon(for: template), size: 22)
                                    Text(template.displayName)
                                        .font(StudioTheme.buttonFont)
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 42)
                                .background(isSelected ? StudioTheme.coral : Color.white.opacity(0.09))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(isSelected ? Color.white.opacity(0.28) : Color.white.opacity(0.10), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer(minLength: 8)

                Button {
                    if vm.activeScreenShareParticipantID != nil {
                        vm.stopScreenShare()
                    } else {
                        Task { await vm.refreshScreenTargets() }
                        showScreenPicker = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        StudioIconView(icon: .shareScreen, size: 22)
                        Text(vm.activeScreenShareParticipantID == nil ? "Share Screen" : "Stop Share")
                    }
                }
                .buttonStyle(
                    StudioSecondaryButtonStyle(
                        isActive: vm.activeScreenShareParticipantID != nil,
                        activeColor: vm.activeScreenShareParticipantID != nil ? StudioTheme.liveRed : StudioTheme.cyan,
                        minHeight: 42
                    )
                )

                Button {
                    openWindow(id: "teleprompter")
                } label: {
                    HStack(spacing: 8) {
                        StudioIconView(icon: .teleprompter, size: 22)
                        Text("Prompter")
                    }
                }
                .buttonStyle(StudioSecondaryButtonStyle(minHeight: 42))
            }
            .padding(.horizontal, 18)

            // Greenroom & Stage Participant Dock
            greenroomDock
        }
    }

    private var greenroomDock: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                StudioSectionHeader(title: "Stage & Greenroom Backstage", customIcon: .inviteGuest, tint: .primary)

                Spacer()

                Button {
                    vm.addDemoGuestToGreenroom()
                } label: {
                    HStack(spacing: 7) {
                        StudioIconView(icon: .inviteGuest, size: 20)
                        Text("Add Guest")
                    }
                }
                .buttonStyle(StudioSecondaryButtonStyle(minHeight: 38))

                Button {
                    vm.copyGuestInviteLink()
                } label: {
                    HStack(spacing: 7) {
                        StudioIconView(icon: .inviteGuest, size: 20)
                        Text("Copy Invite Link")
                    }
                }
                .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.coral, minHeight: 38))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(vm.participants) { participant in
                        participantDockCard(participant)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(StudioTheme.chromeBg)
    }

    private func participantDockCard(_ participant: Participant) -> some View {
        let onStage = participant.placement == .onStage
        let isSelected = vm.selectedParticipantID == participant.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(onStage ? StudioTheme.liveGreen : StudioTheme.amber)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 1) {
                    Text(participant.displayName)
                        .font(StudioTheme.cardTitleFont)
                        .lineLimit(1)
                    Text(participant.roleLabel)
                        .font(StudioTheme.subtitleFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(onStage ? "ON STAGE" : "BACKSTAGE")
                    .font(StudioTheme.badgeFont)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(onStage ? StudioTheme.liveGreen.opacity(0.22) : StudioTheme.amber.opacity(0.22))
                    .foregroundStyle(onStage ? StudioTheme.liveGreen : StudioTheme.amber)
                    .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                Button(onStage ? "Send Backstage" : "Add to Stage") {
                    vm.toggleStagePlacement(for: participant.id)
                }
                .buttonStyle(
                    StudioPrimaryButtonStyle(
                        fill: onStage ? Color.white.opacity(0.18) : StudioTheme.coral,
                        minHeight: 36,
                        fullWidth: true
                    )
                )

                Button {
                    vm.toggleParticipantMute(participant.id)
                } label: {
                    StudioIconView(icon: participant.isMuted ? .micOff : .micOn, size: 22)
                        .frame(width: 38, height: 38)
                        .background(participant.isMuted ? StudioTheme.liveRed.opacity(0.28) : Color.white.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(participant.isMuted ? "Unmute Mic" : "Mute Mic")

                if participant.kind == .localCamera {
                    Button {
                        vm.toggleSpeakerMonitoring()
                    } label: {
                        StudioIconView(icon: vm.monitoringEnabled ? .speakerOn : .speakerOff, size: 22)
                            .frame(width: 38, height: 38)
                            .background(vm.monitoringEnabled ? Color.white.opacity(0.10) : StudioTheme.liveRed.opacity(0.28))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(vm.monitoringEnabled ? "Mute Speaker" : "Unmute Speaker")
                }

                Button {
                    vm.toggleParticipantVideo(participant.id)
                } label: {
                    StudioIconView(icon: participant.isVideoHidden ? .camOff : .camOn, size: 22)
                        .frame(width: 38, height: 38)
                        .background(participant.isVideoHidden ? StudioTheme.liveRed.opacity(0.28) : Color.white.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(participant.isVideoHidden ? "Show Camera" : "Hide Camera")
            }
        }
        .padding(14)
        .frame(width: participant.kind == .localCamera ? 304 : 268)
        .background(isSelected ? StudioTheme.cardElevatedBg : StudioTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? StudioTheme.coral : StudioTheme.hairline, lineWidth: isSelected ? 1.8 : 1)
        )
        .onTapGesture {
            vm.selectedParticipantID = participant.id
        }
    }

    // MARK: - Right Inspector Column

    private var rightInspectorColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(InspectorTab.allCases) { tab in
                    let active = selectedTab == tab
                    Button {
                        selectedTab = tab
                    } label: {
                        VStack(spacing: 5) {
                            StudioIconView(icon: tab.customIcon, size: 28)
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                        .background(active ? StudioTheme.coral.opacity(0.24) : Color.white.opacity(0.03))
                        .foregroundStyle(active ? .white : .secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(active ? StudioTheme.coral.opacity(0.8) : Color.clear, lineWidth: 1.4)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(StudioTheme.chromeBg)

            Divider().overlay(StudioTheme.hairline)

            Group {
                switch selectedTab {
                case .engagement:
                    ChatEngagementTabView(vm: vm)
                case .brand:
                    BrandMediaTabView(vm: vm)
                case .vibe:
                    VibeSoundboardTabView(vm: vm, onOpenSoundboardTab: { selectedTab = .soundboard })
                case .soundboard:
                    SoundboardTabView(vm: vm)
                case .host:
                    HostToolsTabView(vm: vm)
                case .destinations:
                    DestinationsMixerTabView(vm: vm)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(StudioTheme.panelBg)
    }

    // MARK: - Bottom Status Bar

    private var bottomStatusBar: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(StudioTheme.liveGreen)
                .frame(width: 9, height: 9)
            Text(vm.lastStatusMessage)
                .font(StudioTheme.subtitleFont)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            HStack(spacing: 8) {
                Button {
                    vm.isMicMuted.toggle()
                    vm.updateAudioSettings()
                } label: {
                    StudioIconView(icon: vm.isMicMuted ? .micOff : .micOn, size: 19)
                        .frame(width: 26, height: 26)
                        .background(vm.isMicMuted ? StudioTheme.liveRed.opacity(0.25) : Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(vm.isMicMuted ? "Unmute Mic" : "Mute Mic")

                Button {
                    showSpeakerPopover.toggle()
                } label: {
                    StudioIconView(icon: vm.monitoringEnabled ? .speakerOn : .speakerOff, size: 19)
                        .frame(width: 26, height: 26)
                        .background(vm.monitoringEnabled ? Color.white.opacity(0.08) : StudioTheme.liveRed.opacity(0.25))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(vm.monitoringEnabled ? "Speaker Control (\(Int(vm.monitoringVolume * 100))%)" : "Speaker Muted")
                .popover(isPresented: $showSpeakerPopover, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Speaker Output")
                                .font(StudioTheme.cardTitleFont)
                            Spacer()
                            Text(vm.monitoringEnabled ? "\(Int(vm.monitoringVolume * 100))%" : "Muted")
                                .font(.system(size: 13, weight: .bold).monospacedDigit())
                                .foregroundStyle(vm.monitoringEnabled ? .secondary : StudioTheme.liveRed)
                        }

                        HStack(spacing: 10) {
                            Button {
                                vm.toggleSpeakerMonitoring()
                            } label: {
                                StudioIconView(icon: vm.monitoringEnabled ? .speakerOn : .speakerOff, size: 22)
                                    .frame(width: 36, height: 36)
                                    .background(vm.monitoringEnabled ? StudioTheme.cyan.opacity(0.22) : StudioTheme.liveRed.opacity(0.28))
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Slider(value: $vm.monitoringVolume, in: 0...1.0)
                                .disabled(!vm.monitoringEnabled)
                                .onChange(of: vm.monitoringVolume) { _, _ in
                                    vm.updateAudioSettings()
                                }
                        }
                    }
                    .padding(14)
                    .frame(width: 260)
                }

                ProgressView(value: Double(vm.audioMeters.masterLevel), total: 1.0)
                    .frame(width: 110)
                    .tint(vm.audioMeters.masterLevel > 0.85 ? StudioTheme.liveRed : StudioTheme.liveGreen)
            }

            Text("Voice FX: \(vm.activeVoiceFX.displayName)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(Color(red: 0.048, green: 0.056, blue: 0.092))
    }

    // MARK: - Sheets & Popovers

    private var newStudioSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Create Reusable Studio")
                .font(.title2.bold())
            TextField("Studio Name", text: $newStudioName)
                .textFieldStyle(.roundedBorder)
                .font(StudioTheme.bodyFont)
            Picker("Orientation", selection: $newStudioOrientation) {
                ForEach(CanvasOrientation.allCases) { o in
                    Text(o.displayName).tag(o)
                }
            }
            .font(StudioTheme.bodyFont)
            HStack(spacing: 12) {
                Spacer()
                Button("Cancel") { showNewStudioSheet = false }
                    .buttonStyle(StudioSecondaryButtonStyle(minHeight: 38))
                Button("Create Studio") {
                    vm.createStudio(name: newStudioName, orientation: newStudioOrientation)
                    newStudioName = ""
                    showNewStudioSheet = false
                }
                .buttonStyle(StudioPrimaryButtonStyle(minHeight: 38))
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private var screenSharePickerPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Share Display or Window")
                    .font(.title3.bold())
                Spacer()
                Button {
                    Task { await vm.refreshScreenTargets() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Refresh Displays & Windows")
            }

            // Native macOS SCContentSharingPicker — works immediately without System Settings!
            Button {
                showScreenPicker = false
                vm.presentNativeScreenPicker()
            } label: {
                HStack(spacing: 10) {
                    StudioIconView(icon: .shareScreen, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Choose Display or Window")
                            .font(.system(size: 14, weight: .bold))
                        Text("Opens native macOS Screen Sharing Picker")
                            .font(.system(size: 11, weight: .medium))
                            .opacity(0.85)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.cyan, minHeight: 50, fullWidth: true))

            if vm.availableScreenTargets.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Or grant Screen Recording permission in System Settings to quick-pick windows right here:")
                        .font(StudioTheme.subtitleFont)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button("Request Permission") {
                            vm.requestScreenRecordingPermission()
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(minHeight: 36, fullWidth: true))

                        Button("Open Settings") {
                            vm.openScreenRecordingSettings()
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(minHeight: 36, fullWidth: true))
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Divider().overlay(StudioTheme.hairline)

                Text("Quick Pick")
                    .font(StudioTheme.subtitleFont)
                    .foregroundStyle(.secondary)

                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(vm.availableScreenTargets) { target in
                            Button {
                                vm.startScreenShare(target: target)
                                showScreenPicker = false
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: target.kind == .display ? "display" : "macwindow")
                                        .font(.system(size: 18))
                                        .foregroundStyle(StudioTheme.cyan)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(target.title)
                                            .font(StudioTheme.cardTitleFont)
                                            .lineLimit(1)
                                        Text(target.subtitle)
                                            .font(StudioTheme.subtitleFont)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(12)
                                .background(Color.white.opacity(0.07))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .padding(18)
        .frame(width: 400)
    }

    private func layoutCustomIcon(for template: LayoutTemplate) -> StudioCustomIcon {
        switch template {
        case .solo: return .layoutSolo
        case .sideBySide: return .layoutSplit
        case .grid: return .layoutGrid
        case .pictureInPicture: return .layoutPiP
        case .screenWithHost: return .layoutScreenHost
        case .screenWithStrip: return .layoutScreenStrip
        case .custom: return .layoutGrid
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
