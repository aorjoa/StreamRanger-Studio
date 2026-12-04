import AppKit
import StreamRangerAI
import StreamRangerCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Chat & Audience Engagement Tab

struct ChatEngagementTabView: View {
    @Bindable var vm: StudioViewModel
    @State private var testAuthor = "demo_viewer"
    @State private var testMessage = ""
    @State private var testPlatform: ChatPlatform = .youtube

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // On-Screen Floating Live Chat Overlay (Transparent YouTube/Twitch Style)
                StudioCard {
                    HStack {
                        StudioSectionHeader(title: "Floating Chat Overlay", customIcon: .chat, tint: StudioTheme.liveGreen)
                        Spacer()
                        Button(vm.liveChatOverlay.isVisible ? "Hide Overlay" : "Show on Screen") {
                            vm.toggleLiveChatOverlay()
                        }
                        .buttonStyle(
                            StudioPrimaryButtonStyle(
                                fill: vm.liveChatOverlay.isVisible ? StudioTheme.liveGreen : StudioTheme.coral,
                                minHeight: 34
                            )
                        )
                    }

                    Text("Display live scrolling viewer messages (`@handle` + badge + shadowed text) directly over your camera.")
                        .font(StudioTheme.subtitleFont)
                        .foregroundStyle(.secondary)

                    // Side & Backdrop
                    HStack(spacing: 8) {
                        Picker("Position", selection: $vm.liveChatOverlay.position) {
                            ForEach(ChatOverlayPosition.allCases) { pos in
                                Text(pos.displayName).tag(pos)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .onChange(of: vm.liveChatOverlay.position) { _, _ in vm.syncCompositorSnapshot() }

                        Picker("Backdrop", selection: $vm.liveChatOverlay.backdrop) {
                            ForEach(ChatOverlayBackdrop.allCases) { bg in
                                Text(bg.displayName).tag(bg)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 124)
                        .onChange(of: vm.liveChatOverlay.backdrop) { _, _ in vm.syncCompositorSnapshot() }
                    }

                    // Handle Color Style
                    Picker("Handle Style", selection: $vm.liveChatOverlay.usernameStyle) {
                        ForEach(ChatUsernameStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .onChange(of: vm.liveChatOverlay.usernameStyle) { _, _ in vm.syncCompositorSnapshot() }

                    // Text Size + Max Messages
                    HStack(spacing: 10) {
                        Text("Size")
                            .font(StudioTheme.bodyMediumFont)
                            .foregroundStyle(.secondary)
                        Slider(value: $vm.liveChatOverlay.fontSize, in: 20...44, step: 1)
                            .onChange(of: vm.liveChatOverlay.fontSize) { _, _ in vm.syncCompositorSnapshot() }
                        Text("\(Int(vm.liveChatOverlay.fontSize))pt")
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }

                    HStack(spacing: 12) {
                        Stepper("Max: \(vm.liveChatOverlay.maxMessages)", value: $vm.liveChatOverlay.maxMessages, in: 3...10)
                            .font(StudioTheme.bodyMediumFont)
                            .onChange(of: vm.liveChatOverlay.maxMessages) { _, _ in vm.syncCompositorSnapshot() }

                        Spacer()

                        Toggle("Badges", isOn: $vm.liveChatOverlay.showBadges)
                            .toggleStyle(.switch)
                            .font(StudioTheme.bodyMediumFont)
                            .onChange(of: vm.liveChatOverlay.showBadges) { _, _ in vm.syncCompositorSnapshot() }
                    }
                }

                // Unified Live Chat Feed
                StudioCard {
                    HStack {
                        StudioSectionHeader(title: "Unified Live Chat", customIcon: .chat, tint: StudioTheme.cyan)
                        Spacer()
                        if !vm.chatMessages.isEmpty {
                            Button("Clear") {
                                vm.clearLiveChat()
                            }
                            .buttonStyle(StudioSecondaryButtonStyle(minHeight: 32))
                        }
                        Button(vm.isSimulatedChatActive ? "Stop Sim" : "Start Live Sim") {
                            vm.toggleSimulatedChat()
                        }
                        .buttonStyle(
                            StudioPrimaryButtonStyle(
                                fill: vm.isSimulatedChatActive ? StudioTheme.liveRed : StudioTheme.amber,
                                minHeight: 34
                            )
                        )
                    }

                    if vm.chatMessages.isEmpty {
                        Text("Start **Live Sim** or post a message below to see messages scroll live on screen or pin a single comment.")
                            .font(StudioTheme.bodyFont)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(vm.chatMessages.suffix(12).reversed()) { msg in
                                let isPinned = vm.pinnedComment?.id == msg.id
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 8) {
                                        Text(msg.platform.displayName.uppercased())
                                            .font(StudioTheme.badgeFont)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(StudioTheme.color(fromHex: msg.platform.badgeHex).opacity(0.28))
                                            .clipShape(Capsule())
                                        Text("@\(msg.authorHandle ?? msg.authorName)")
                                            .font(StudioTheme.cardTitleFont)
                                            .foregroundStyle(Color(red: 0.30, green: 0.88, blue: 0.32))
                                        Spacer()
                                    }
                                    Text(msg.text)
                                        .font(StudioTheme.bodyFont)
                                        .foregroundStyle(.white.opacity(0.95))

                                    Button(isPinned ? "Hide Pinned Card" : "Pin Highlight Card on Stage") {
                                        vm.togglePinComment(msg)
                                    }
                                    .buttonStyle(
                                        StudioPrimaryButtonStyle(
                                            fill: isPinned ? Color.white.opacity(0.18) : StudioTheme.coral,
                                            minHeight: 34,
                                            fullWidth: true
                                        )
                                    )
                                }
                                .padding(12)
                                .background(isPinned ? StudioTheme.coral.opacity(0.18) : Color.white.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(isPinned ? StudioTheme.coral : Color.white.opacity(0.08), lineWidth: 1.2)
                                )
                            }
                        }
                    }

                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Picker("", selection: $testPlatform) {
                                Text("YouTube").tag(ChatPlatform.youtube)
                                Text("Kick").tag(ChatPlatform.kick)
                                Text("LinkedIn").tag(ChatPlatform.linkedin)
                            }
                            .frame(width: 96)
                            .labelsHidden()

                            TextField("@username", text: $testAuthor)
                                .textFieldStyle(.roundedBorder)
                                .font(StudioTheme.bodyFont)
                        }

                        HStack(spacing: 8) {
                            TextField("พิมพ์ข้อความภาษาไทย / English…", text: $testMessage)
                                .textFieldStyle(.roundedBorder)
                                .font(StudioTheme.bodyFont)
                                .onSubmit { sendTest() }

                            Button("Send") { sendTest() }
                                .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.cyan, minHeight: 34))
                        }
                    }
                }

                // Interactive Live Polls
                StudioCard {
                    HStack {
                        StudioSectionHeader(title: "Interactive Poll", customIcon: .poll, tint: StudioTheme.coral)
                        Spacer()
                        Button(vm.activePoll.isVisibleOnStage ? "Hide Poll" : "Show on Stage") {
                            vm.togglePollOnStage()
                        }
                        .buttonStyle(
                            StudioPrimaryButtonStyle(
                                fill: vm.activePoll.isVisibleOnStage ? Color.white.opacity(0.20) : StudioTheme.coral,
                                minHeight: 34
                            )
                        )
                    }

                    TextField("Poll Question", text: Binding(
                        get: { vm.activePoll.question },
                        set: {
                            vm.activePoll.question = $0
                            vm.syncCompositorSnapshot()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(StudioTheme.bodyFont)

                    ForEach(vm.activePoll.options) { option in
                        HStack(spacing: 10) {
                            Text(option.label)
                                .font(StudioTheme.bodyMediumFont)
                            Spacer()
                            Text("\(option.votes)")
                                .font(.system(size: 15, weight: .bold).monospacedDigit())
                                .foregroundStyle(StudioTheme.coral)
                            Button("+1 Vote") {
                                vm.voteInPoll(optionID: option.id)
                            }
                            .buttonStyle(StudioSecondaryButtonStyle(minHeight: 34))
                        }
                        .padding(10)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                // Custom QR Code Generator
                StudioCard {
                    HStack {
                        StudioSectionHeader(title: "Custom QR Code", customIcon: .qrCode, tint: StudioTheme.liveGreen)
                        Spacer()
                        Button(vm.qrCode.isVisible ? "Hide QR" : "Show QR") {
                            vm.toggleQRCodeOnStage()
                        }
                        .buttonStyle(
                            StudioPrimaryButtonStyle(
                                fill: vm.qrCode.isVisible ? Color.white.opacity(0.20) : StudioTheme.liveGreen,
                                minHeight: 34
                            )
                        )
                    }

                    TextField("Destination URL", text: Binding(
                        get: { vm.qrCode.urlString },
                        set: { vm.qrCode.urlString = $0; vm.syncCompositorSnapshot() }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(StudioTheme.bodyFont)

                    TextField("Banner Caption", text: Binding(
                        get: { vm.qrCode.caption },
                        set: { vm.qrCode.caption = $0; vm.syncCompositorSnapshot() }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(StudioTheme.bodyFont)

                    Picker("Corner Placement", selection: Binding(
                        get: { vm.qrCode.placement },
                        set: { vm.qrCode.placement = $0; vm.syncCompositorSnapshot() }
                    )) {
                        ForEach(CornerPlacement.allCases) { corner in
                            Text(corner.displayName).tag(corner)
                        }
                    }
                    .font(StudioTheme.bodyFont)
                }
            }
            .padding(16)
        }
    }

    private func sendTest() {
        vm.sendTestChatMessage(author: testAuthor, text: testMessage, platform: testPlatform)
        testMessage = ""
    }
}

// MARK: - 2. Custom Branding, Media & On-Device AI Backgrounds Tab

struct BrandMediaTabView: View {
    @Bindable var vm: StudioViewModel
    @State private var newBannerTitle = ""
    @State private var newBannerSubtitle = ""
    @State private var newBannerStyle: BannerStyle = .lowerThird

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // On-Device AI Backgrounds
                StudioCard(accentBorder: StudioTheme.amber.opacity(0.45)) {
                    StudioSectionHeader(title: "AI Backgrounds (On-Device)", customIcon: .aiBackdrop, tint: StudioTheme.amber)

                    TextField("Describe your custom studio backdrop…", text: $vm.aiBackgroundPrompt, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                        .font(StudioTheme.bodyFont)

                    Picker("Style", selection: $vm.aiBackgroundStyle) {
                        ForEach(AIBackgroundStyleChoice.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .font(StudioTheme.bodyFont)

                    Button {
                        vm.generateAIBackground()
                    } label: {
                        if vm.isGeneratingAIBackground {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Generating Backdrop…")
                            }
                        } else {
                            HStack(spacing: 8) {
                                StudioIconView(icon: .aiBackdrop, size: 24)
                                Text("Generate AI Backdrop")
                            }
                        }
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.coral, minHeight: 42, fullWidth: true))
                    .disabled(vm.isGeneratingAIBackground)

                    HStack(spacing: 8) {
                        Button("BG Off") { vm.applyVirtualBackground(.none) }
                            .buttonStyle(StudioSecondaryButtonStyle(minHeight: 36, fullWidth: true))
                        Button("Blur") { vm.applyVirtualBackground(.blur(radius: 14)) }
                            .buttonStyle(StudioSecondaryButtonStyle(minHeight: 36, fullWidth: true))
                        Button("Slate") { vm.applyVirtualBackground(.solidColor(hex: "#141A2C")) }
                            .buttonStyle(StudioSecondaryButtonStyle(minHeight: 36, fullWidth: true))
                    }

                    if !vm.activeStudio.branding.virtualBackgrounds.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(vm.activeStudio.branding.virtualBackgrounds) { bg in
                                    Button {
                                        vm.applyVirtualBackground(.imageFile(path: bg.filePath, prompt: bg.prompt))
                                    } label: {
                                        VStack(spacing: 4) {
                                            if let nsImg = NSImage(contentsOfFile: bg.filePath) {
                                                Image(nsImage: nsImg)
                                                    .resizable()
                                                    .aspectRatio(contentMode: .fill)
                                                    .frame(width: 112, height: 64)
                                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            }
                                            Text(bg.name)
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                                .frame(width: 112)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                // Banners & Tickers
                StudioCard {
                    StudioSectionHeader(title: "Banners & Tickers", customIcon: .brand)

                    ForEach(vm.activeStudio.branding.banners) { banner in
                        let isLive = vm.activeBanner?.id == banner.id
                        VStack(alignment: .leading, spacing: 8) {
                            Text(banner.title)
                                .font(StudioTheme.cardTitleFont)
                                .lineLimit(2)
                            if !banner.subtitle.isEmpty {
                                Text(banner.subtitle)
                                    .font(StudioTheme.subtitleFont)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Button(isLive ? "Hide Banner" : "Show on Stage") {
                                vm.toggleBanner(banner.id)
                            }
                            .buttonStyle(
                                StudioPrimaryButtonStyle(
                                    fill: isLive ? Color.white.opacity(0.20) : StudioTheme.coral,
                                    minHeight: 36,
                                    fullWidth: true
                                )
                            )
                        }
                        .padding(12)
                        .background(isLive ? StudioTheme.coral.opacity(0.18) : Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    VStack(spacing: 8) {
                        TextField("New Banner Title", text: $newBannerTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(StudioTheme.bodyFont)
                        TextField("Subtitle (optional)", text: $newBannerSubtitle)
                            .textFieldStyle(.roundedBorder)
                            .font(StudioTheme.bodyFont)
                        Picker("Style", selection: $newBannerStyle) {
                            Text("Lower-Third").tag(BannerStyle.lowerThird)
                            Text("Scrolling Ticker").tag(BannerStyle.ticker)
                        }
                        .font(StudioTheme.bodyFont)

                        Button("Add & Show Banner") {
                            vm.addBanner(title: newBannerTitle, subtitle: newBannerSubtitle, style: newBannerStyle)
                            newBannerTitle = ""
                            newBannerSubtitle = ""
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(minHeight: 38, fullWidth: true))
                    }
                }

                // Logos, Overlays & Intro/Outro Videos
                StudioCard {
                    StudioSectionHeader(title: "Logos, Overlays & Video Clips", customIcon: .importLogo)

                    HStack(spacing: 10) {
                        Button {
                            pickFile(types: [.png, .jpeg, .heic]) { vm.setLogoFile($0) }
                        } label: {
                            HStack(spacing: 7) {
                                StudioIconView(icon: .importLogo, size: 22)
                                Text("Import Logo")
                            }
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(minHeight: 42, fullWidth: true))

                        Button {
                            pickFile(types: [.png]) { vm.addOverlayFile($0) }
                        } label: {
                            HStack(spacing: 7) {
                                StudioIconView(icon: .brand, size: 22)
                                Text("Add Overlay")
                            }
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(minHeight: 42, fullWidth: true))
                    }

                    Button {
                        pickFile(types: [.movie, .mpeg4Movie, .quickTimeMovie]) { url in
                            vm.playMediaClip(url: url, title: url.deletingPathExtension().lastPathComponent)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            StudioIconView(icon: .playClip, size: 24)
                            Text("Play Intro / Outro Video Clip")
                        }
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.cyan, minHeight: 44, fullWidth: true))

                    if vm.activeMediaParticipantID != nil {
                        Button("Stop Active Clip") {
                            vm.stopMediaClip()
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.liveRed, minHeight: 38, fullWidth: true))
                    }

                    ForEach(vm.activeStudio.branding.overlays) { overlay in
                        let isLive = vm.activeOverlay?.id == overlay.id
                        HStack {
                            Text(overlay.name).font(StudioTheme.bodyMediumFont)
                            Spacer()
                            Button(isLive ? "Hide" : "Show") {
                                vm.toggleOverlay(overlay.id)
                            }
                            .buttonStyle(StudioSecondaryButtonStyle(isActive: isLive, minHeight: 34))
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func pickFile(types: [UTType], onPick: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onPick(url)
        }
    }
}

// MARK: - 3. Filters, Reactions, Voice FX & Soundboard ("Vibrant the Call")

struct VibeSoundboardTabView: View {
    @Bindable var vm: StudioViewModel
    var onOpenSoundboardTab: (() -> Void)? = nil

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private let sakuraPink = Color(red: 1.0, green: 0.48, blue: 0.72)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Cute Cam & Beauty Studio (มุ้งมิ้ง ✨)
                StudioCard(accentBorder: sakuraPink.opacity(0.60)) {
                    HStack {
                        StudioSectionHeader(
                            title: "Cute Cam & Beauty (มุ้งมิ้ง ✨)",
                            customIcon: .cuteCam,
                            tint: sakuraPink
                        )
                        Spacer()
                    }

                    HStack(spacing: 10) {
                        Button {
                            vm.applyOneClickCuteMode()
                        } label: {
                            HStack(spacing: 8) {
                                StudioIconView(icon: .cuteCam, size: 24)
                                Text("โหมดมุ้งมิ้ง 1-Click")
                            }
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(fill: sakuraPink, minHeight: 46, fullWidth: true))

                        Button("Reset") {
                            vm.resetCuteMode()
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(minHeight: 44))
                    }

                    // Face-Tracked AR Accessories
                    Text("AR เกาะหน้าอัตโนมัติ (Face Tracking)")
                        .font(StudioTheme.bodyMediumFont)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: twoColumns, spacing: 8) {
                        ForEach(CuteAccessoryKind.allCases) { item in
                            let active = vm.selectedParticipant?.filterSettings.cuteAccessory == item
                            Button {
                                vm.setCuteAccessory(item)
                            } label: {
                                HStack(spacing: 10) {
                                    StudioIconView(icon: accessoryIcon(for: item), size: 28)
                                    Text(item.displayName)
                                        .font(StudioTheme.buttonFont)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(active ? sakuraPink.opacity(0.32) : Color.white.opacity(0.07))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(active ? sakuraPink : Color.white.opacity(0.10), lineWidth: active ? 1.8 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Animated Camera Frames
                    Text("กรอบ & เอฟเฟกต์มุ้งมิ้งบนกล้อง")
                        .font(StudioTheme.bodyMediumFont)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                    HStack(spacing: 6) {
                        ForEach(CuteCameraFrame.allCases) { frame in
                            let active = vm.selectedParticipant?.filterSettings.cuteFrame == frame
                            Button {
                                vm.setCuteCameraFrame(frame)
                            } label: {
                                VStack(spacing: 5) {
                                    StudioIconView(icon: frameIcon(for: frame), size: 28)
                                    Text(frame.displayName)
                                        .font(.system(size: 11, weight: .bold))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 62)
                                .background(active ? sakuraPink.opacity(0.32) : Color.white.opacity(0.07))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(active ? sakuraPink : Color.white.opacity(0.12), lineWidth: active ? 1.8 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Camera Filters & Dreamy Beauty Sliders
                    Text("ฟิลเตอร์กล้องสวย & ผิวใส (\(vm.selectedParticipant?.displayName ?? "Host"))")
                        .font(StudioTheme.bodyMediumFont)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                    LazyVGrid(columns: twoColumns, spacing: 8) {
                        ForEach(VideoFilterPreset.allCases) { preset in
                            let active = vm.selectedParticipant?.filterSettings.preset == preset
                            Button {
                                vm.setFilterPreset(preset)
                            } label: {
                                HStack(spacing: 9) {
                                    StudioIconView(icon: filterIcon(for: preset), size: 24)
                                    Text(preset.displayName)
                                        .font(StudioTheme.buttonFont)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(active ? sakuraPink.opacity(0.30) : Color.white.opacity(0.07))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(active ? sakuraPink : Color.white.opacity(0.10), lineWidth: active ? 1.6 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if vm.selectedParticipant != nil {
                        VStack(spacing: 10) {
                            sliderRow("ผิวเนียนใส", icon: .filterSoft, value: Binding(
                                get: { vm.selectedParticipant?.filterSettings.beautySmoothness ?? 0 },
                                set: { vm.selectedParticipant?.filterSettings.beautySmoothness = $0 }
                            ), range: 0...1)

                            sliderRow("แก้มอมชมพู", icon: .filterSakura, value: Binding(
                                get: { vm.selectedParticipant?.filterSettings.rosyBlush ?? 0 },
                                set: { vm.selectedParticipant?.filterSettings.rosyBlush = $0 }
                            ), range: 0...1)

                            sliderRow("ความสว่าง", icon: .filterDaylight, value: Binding(
                                get: { vm.selectedParticipant?.filterSettings.brightness ?? 0 },
                                set: { vm.selectedParticipant?.filterSettings.brightness = $0 }
                            ), range: -0.2...0.25)

                            sliderRow("โทนอุ่น", icon: .filterPeach, value: Binding(
                                get: { vm.selectedParticipant?.filterSettings.warmth ?? 0 },
                                set: { vm.selectedParticipant?.filterSettings.warmth = $0 }
                            ), range: -0.5...0.5)

                            sliderRow("ความสดใส", icon: .filterNeon, value: Binding(
                                get: { vm.selectedParticipant?.filterSettings.saturation ?? 1 },
                                set: { vm.selectedParticipant?.filterSettings.saturation = $0 }
                            ), range: 0...1.8)
                        }
                        .padding(.top, 4)
                    }
                }

                // Live Visual Reaction Bursts
                StudioCard {
                    StudioSectionHeader(title: "Live Reaction Bursts", customIcon: .reactSparkles, tint: StudioTheme.amber)

                    HStack(spacing: 8) {
                        ForEach(ReactionEffectKind.allCases) { reaction in
                            Button {
                                vm.triggerReaction(reaction)
                            } label: {
                                VStack(spacing: 5) {
                                    StudioIconView(icon: reactionIcon(for: reaction), size: 30)
                                    Text(reaction.displayName)
                                        .font(.system(size: 11, weight: .bold))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 66)
                                .background(Color.white.opacity(0.09))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Favorite Soundboard SFX (Shows ONLY Starred Favorites; browse Nakhom & All in SFX tab)
                StudioCard {
                    let favoritePads = vm.activeStudio.soundboard.filter(\.isFavorite)
                    HStack(spacing: 6) {
                        StudioSectionHeader(title: "Favorite SFX ★", customIcon: .soundboard, tint: StudioTheme.amber)
                        Spacer()
                        Button {
                            vm.stopAllSoundEffects()
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 11, weight: .bold))
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(0.10))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Stop All Sound Effects")

                        if let openSFX = onOpenSoundboardTab {
                            Button {
                                openSFX()
                            } label: {
                                Text("Nakhom & All →")
                                    .font(.system(size: 12, weight: .bold))
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background(StudioTheme.coral.opacity(0.24))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(StudioTheme.coral.opacity(0.6), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if favoritePads.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("No favorite sound effects yet. Tap the ★ star on any Studio or Nakhom effect in the **SFX** tab to pin it here.")
                                .font(StudioTheme.subtitleFont)
                                .foregroundStyle(.secondary)
                            if let openSFX = onOpenSoundboardTab {
                                Button("Open SFX & Nakhom Tab") {
                                    openSFX()
                                }
                                .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.coral, minHeight: 36, fullWidth: true))
                            }
                        }
                        .padding(.vertical, 6)
                    } else {
                        LazyVGrid(columns: twoColumns, spacing: 10) {
                            ForEach(favoritePads) { item in
                                SoundEffectPadTile(
                                    item: item,
                                    icon: SoundEffectIconMapper.icon(for: item),
                                    onPlay: { vm.triggerSoundEffect(item) },
                                    onToggleFavorite: { vm.toggleFavoriteSoundEffect(id: item.id) },
                                    onDelete: item.builtInSynth == nil ? { vm.removeSoundEffect(id: item.id) } : nil
                                )
                            }
                        }
                    }

                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Text("SFX Volume")
                                .font(StudioTheme.bodyMediumFont)
                            Slider(value: $vm.soundboardVolume, in: 0...1.5)
                                .onChange(of: vm.soundboardVolume) { _, _ in vm.updateAudioSettings() }
                        }
                        Toggle("Auto-Duck Mic When Soundboard Fires", isOn: $vm.autoDuckingEnabled)
                            .toggleStyle(.switch)
                            .font(StudioTheme.bodyFont)
                            .onChange(of: vm.autoDuckingEnabled) { _, _ in vm.updateAudioSettings() }
                    }
                }

                // Live Voice FX Rack
                StudioCard {
                    StudioSectionHeader(title: "Live Voice FX", customIcon: .voiceFX, tint: StudioTheme.liveGreen)

                    LazyVGrid(columns: twoColumns, spacing: 10) {
                        ForEach(VoiceFXPreset.allCases) { preset in
                            let active = vm.activeVoiceFX == preset
                            Button {
                                vm.selectVoiceFX(preset)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: preset.symbolName)
                                        .font(.system(size: 16, weight: .semibold))
                                    Text(preset.displayName)
                                        .font(StudioTheme.buttonFont)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(active ? StudioTheme.coral.opacity(0.30) : Color.white.opacity(0.07))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(active ? StudioTheme.coral : Color.white.opacity(0.10), lineWidth: active ? 1.6 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func sliderRow(_ title: String, icon: StudioCustomIcon, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            StudioIconView(icon: icon, size: 20)
            Text(title)
                .font(StudioTheme.bodyMediumFont)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            Slider(value: value, in: range)
        }
    }

    private func accessoryIcon(for kind: CuteAccessoryKind) -> StudioCustomIcon {
        switch kind {
        case .none: return .arNone
        case .catEars: return .arCatEars
        case .bunnyEars: return .arBunnyEars
        case .sakuraCrown: return .arSakuraCrown
        case .heartCrown: return .arHeartCrown
        case .angelHalo: return .arAngelHalo
        case .starGlasses: return .arStarGlasses
        case .fairySparkles: return .arFairyAura
        }
    }

    private func frameIcon(for frame: CuteCameraFrame) -> StudioCustomIcon {
        switch frame {
        case .none: return .arNone
        case .sakuraPetals: return .frameSakura
        case .twinkleStars: return .frameTwinkle
        case .floatingHearts: return .frameHearts
        case .kawaiiRibbon: return .frameRibbon
        }
    }

    private func filterIcon(for preset: VideoFilterPreset) -> StudioCustomIcon {
        switch preset {
        case .natural: return .filterNatural
        case .peachGlow: return .filterPeach
        case .sakuraDream: return .filterSakura
        case .koreanMilk: return .filterMilk
        case .goldenHour: return .filterGolden
        case .warmStudio: return .filterWarm
        case .crispDaylight: return .filterDaylight
        case .cinemaTealOrange: return .filterCinema
        case .neonVibe: return .filterNeon
        case .softBeauty: return .filterSoft
        case .monochromeEditorial: return .filterBW
        }
    }

    private func reactionIcon(for kind: ReactionEffectKind) -> StudioCustomIcon {
        switch kind {
        case .confetti: return .reactConfetti
        case .applauseSpark: return .reactSparkles
        case .fireBurst: return .reactFire
        case .heartFloat: return .reactHearts
        case .spotlightFlash: return .reactStrobe
        }
    }
}

// MARK: - 3B. Dedicated Sound Effect Tab (Nakhom Pack, Favorites & Studio SFX)

enum SoundEffectIconMapper {
    static func icon(for item: SoundEffectItem) -> StudioCustomIcon {
        if let synth = item.builtInSynth {
            switch synth {
            case .applause: return .sfxApplause
            case .taDa: return .sfxTaDa
            case .rimshot: return .sfxRimshot
            case .sadTrombone: return .sfxSadFail
            case .ding: return .sfxDing
            case .popChime: return .sfxPopChime
            case .airhorn: return .sfxAirhorn
            case .drumroll: return .sfxDrumroll
            case .whoosh: return .sfxWhoosh
            case .suspenseHit: return .sfxSuspense
            case .comedyBoing: return .sfxBoing
            case .censorBleep: return .sfxBleep
            case .laughTrack: return .sfxLaugh
            case .recordScratch: return .sfxScratch
            }
        }
        return item.category == .nakhom ? .sfxLaugh : .sfxVoicePad
    }
}

private struct SoundEffectPadTile: View {
    let item: SoundEffectItem
    let icon: StudioCustomIcon
    let onPlay: () -> Void
    let onToggleFavorite: () -> Void
    var onRename: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    var body: some View {
        let padColor = StudioTheme.color(fromHex: item.colorHex)
        ZStack(alignment: .topTrailing) {
            Button(action: onPlay) {
                HStack(spacing: 9) {
                    StudioIconView(icon: icon, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .padding(.trailing, 18)

                        if let dur = item.durationSeconds {
                            Text(String(format: "%.1fs", dur))
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.68))
                        } else if let key = item.shortcutKey {
                            Text("⌘⌥\(key)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.68))
                        } else if item.category == .custom {
                            Text("Custom")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 68)
                .background(padColor.opacity(0.22))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(item.isFavorite ? StudioTheme.amber.opacity(0.85) : padColor.opacity(0.55), lineWidth: item.isFavorite ? 1.6 : 1.2)
                )
            }
            .buttonStyle(.plain)
            .help(item.name)

            Button(action: onToggleFavorite) {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(item.isFavorite ? StudioTheme.amber : Color.white.opacity(0.45))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .padding(4)
            .help(item.isFavorite ? "Remove from Favorites" : "Add to Favorites ★")
        }
        .contextMenu {
            Button(item.isFavorite ? "Remove from Favorites" : "Add to Favorites ★") {
                onToggleFavorite()
            }
            if let onRename {
                Button("Rename Pad…") {
                    onRename()
                }
            }
            if let onDelete {
                Divider()
                Button("Delete Pad", role: .destructive) {
                    onDelete()
                }
            }
        }
    }
}

private enum SoundboardSubTab: String, CaseIterable, Identifiable {
    case nakhom = "Nakhom"
    case favorites = "★ Favs"
    case studio = "Studio"

    var id: String { rawValue }
}

struct SoundboardTabView: View {
    @Bindable var vm: StudioViewModel
    @State private var selectedSubTab: SoundboardSubTab = .nakhom
    @State private var searchText = ""
    @State private var showVoicePadSheet = false
    @State private var customPadName = ""
    @State private var customPadPhrase = ""
    @State private var customVoiceStyle: ComedyVoiceStyle = .deepUncle
    @State private var renamingItem: SoundEffectItem? = nil
    @State private var renameDraft = ""

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var nakhomCount: Int {
        vm.activeStudio.soundboard.filter { $0.category == .nakhom }.count
    }

    private var favoriteCount: Int {
        vm.activeStudio.soundboard.filter(\.isFavorite).count
    }

    private var filteredPads: [SoundEffectItem] {
        let base: [SoundEffectItem]
        switch selectedSubTab {
        case .nakhom:
            base = vm.activeStudio.soundboard.filter { $0.category == .nakhom }
        case .favorites:
            base = vm.activeStudio.soundboard.filter(\.isFavorite)
        case .studio:
            base = vm.activeStudio.soundboard.filter { $0.category == .studio || $0.category == .custom }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header & Soundboard Controls
                StudioCard {
                    HStack(spacing: 8) {
                        StudioSectionHeader(title: "Soundboard & Nakhom SFX", customIcon: .soundboard, tint: StudioTheme.coral)
                        Spacer()
                        Button {
                            vm.stopAllSoundEffects()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "stop.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Stop")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(StudioTheme.liveRed.opacity(0.24))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(StudioTheme.liveRed.opacity(0.6), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Stop all currently playing sound effects")
                    }

                    // Sub-Tab Switcher: Nakhom / Favorites / Studio
                    Picker("Category", selection: $selectedSubTab) {
                        Text("Nakhom (\(nakhomCount))").tag(SoundboardSubTab.nakhom)
                        Text("★ Favs (\(favoriteCount))").tag(SoundboardSubTab.favorites)
                        Text("Studio & Custom").tag(SoundboardSubTab.studio)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)

                    // Search Bar
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("ค้นหาเสียง / Search SFX…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(StudioTheme.bodyFont)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    // Action Buttons (Create Voice Pad / Import Audio / Import .zip Pack)
                    HStack(spacing: 6) {
                        Button {
                            showVoicePadSheet = true
                        } label: {
                            HStack(spacing: 5) {
                                StudioIconView(icon: .sfxVoicePad, size: 15)
                                Text("สร้างเสียงพูด")
                                    .font(.system(size: 11.5, weight: .bold))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(StudioTheme.coral.opacity(0.24))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(StudioTheme.coral.opacity(0.55), lineWidth: 1))
                        }
                        .buttonStyle(.plain)

                        Button {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.audio]
                            if panel.runModal() == .OK, let url = panel.url {
                                vm.importCustomSoundEffect(url: url)
                            }
                        } label: {
                            Label("Audio", systemImage: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                                .background(Color.white.opacity(0.09))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.zip]
                            if panel.runModal() == .OK, let url = panel.url {
                                vm.importNakhomPackZip(url: url)
                            }
                        } label: {
                            Label(".zip Pack", systemImage: "archivebox.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                                .background(Color.white.opacity(0.09))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    // Master SFX Volume & Auto-Duck
                    VStack(spacing: 8) {
                        HStack(spacing: 10) {
                            Text("SFX Volume")
                                .font(StudioTheme.bodyMediumFont)
                            Slider(value: $vm.soundboardVolume, in: 0...1.5)
                                .onChange(of: vm.soundboardVolume) { _, _ in vm.updateAudioSettings() }
                        }
                        Toggle("Auto-Duck Mic When Soundboard Fires", isOn: $vm.autoDuckingEnabled)
                            .toggleStyle(.switch)
                            .font(StudioTheme.subtitleFont)
                            .onChange(of: vm.autoDuckingEnabled) { _, _ in vm.updateAudioSettings() }
                    }
                }

                // Sound Pads Grid
                StudioCard {
                    HStack {
                        Text(selectedSubTab == .nakhom
                             ? "Nakhom Sound Pack (กด ★ เพื่อปักหมุดไปแท็บ Vibe)"
                             : (selectedSubTab == .favorites ? "Starred Favorites ★" : "Studio & Custom Sound Effects"))
                            .font(StudioTheme.subtitleFont)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(filteredPads.count)")
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if filteredPads.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if selectedSubTab == .nakhom {
                                Text("No Nakhom clips installed yet. Click **.zip Pack** above to import `nakhom_sfx_mp3.zip`.")
                                    .font(StudioTheme.bodyFont)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("No sound effects match this filter.")
                                    .font(StudioTheme.bodyFont)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 8)
                    } else {
                        LazyVGrid(columns: twoColumns, spacing: 10) {
                            ForEach(filteredPads) { item in
                                SoundEffectPadTile(
                                    item: item,
                                    icon: SoundEffectIconMapper.icon(for: item),
                                    onPlay: { vm.triggerSoundEffect(item) },
                                    onToggleFavorite: { vm.toggleFavoriteSoundEffect(id: item.id) },
                                    onRename: {
                                        renamingItem = item
                                        renameDraft = item.name
                                    },
                                    onDelete: item.builtInSynth == nil ? { vm.removeSoundEffect(id: item.id) } : nil
                                )
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .sheet(isPresented: $showVoicePadSheet) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    StudioIconView(icon: .sfxVoicePad, size: 28)
                    Text("สร้างปุ่มเสียงพูดฮาๆ (Custom Voice Pad)")
                        .font(.title3.bold())
                }

                Text("พิมพ์คำพูดหรือมุกภาษาไทย/อังกฤษที่อยากให้กดเล่นบน Soundboard ได้เลย")
                    .font(StudioTheme.subtitleFont)
                    .foregroundStyle(.secondary)

                TextField("ชื่อปุ่ม (เช่น โอ๊ยยย!, เอาอีกแล้ว!)", text: $customPadName)
                    .textFieldStyle(.roundedBorder)
                    .font(StudioTheme.bodyFont)

                TextField("ข้อความที่จะให้พูด (ไทย / English)…", text: $customPadPhrase)
                    .textFieldStyle(.roundedBorder)
                    .font(StudioTheme.bodyFont)

                VStack(alignment: .leading, spacing: 6) {
                    Text("สไตล์เสียงตลก")
                        .font(StudioTheme.bodyMediumFont)
                        .foregroundStyle(.secondary)
                    Picker("สไตล์เสียง", selection: $customVoiceStyle) {
                        ForEach(ComedyVoiceStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                HStack {
                    Button("ยกเลิก") {
                        showVoicePadSheet = false
                    }
                    .buttonStyle(StudioSecondaryButtonStyle(minHeight: 38))
                    Spacer()
                    Button("สร้าง & ทดลองฟัง") {
                        vm.createCustomVoicePad(
                            name: customPadName,
                            phrase: customPadPhrase,
                            style: customVoiceStyle
                        )
                        customPadName = ""
                        customPadPhrase = ""
                        showVoicePadSheet = false
                    }
                    .disabled(customPadPhrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.coral, minHeight: 38))
                }
            }
            .padding(22)
            .frame(width: 460)
        }
        .alert("Rename Sound Pad", isPresented: Binding(
            get: { renamingItem != nil },
            set: { if !$0 { renamingItem = nil } }
        )) {
            TextField("New pad name", text: $renameDraft)
            Button("Save") {
                if let target = renamingItem {
                    vm.renameSoundEffect(id: target.id, newName: renameDraft)
                }
                renamingItem = nil
            }
            Button("Cancel", role: .cancel) {
                renamingItem = nil
            }
        }
    }
}

// MARK: - 4. Host & Team Tools Tab (Teleprompter + Studio Notes + Team Info)

struct HostToolsTabView: View {
    @Bindable var vm: StudioViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioCard {
                    StudioSectionHeader(title: "Built-In Teleprompter", customIcon: .teleprompter, tint: StudioTheme.coral)

                    Button {
                        openWindow(id: "teleprompter")
                    } label: {
                        HStack(spacing: 8) {
                            StudioIconView(icon: .teleprompter, size: 24)
                            Text("Pop Out Floating HUD Near Camera")
                        }
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.coral, minHeight: 44, fullWidth: true))

                    TextEditor(text: Binding(
                        get: { vm.activeStudio.teleprompterScript.body },
                        set: {
                            var s = vm.activeStudio
                            s.teleprompterScript.body = $0
                            vm.activeStudio = s
                        }
                    ))
                    .font(.system(size: 15))
                    .frame(height: 190)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Color.black.opacity(0.28))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    HStack(spacing: 10) {
                        Button(vm.isTeleprompterScrolling ? "Pause Scroll" : "Start Scroll") {
                            vm.isTeleprompterScrolling.toggle()
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(isActive: vm.isTeleprompterScrolling, minHeight: 38, fullWidth: true))

                        Button("Reset Top") {
                            vm.isTeleprompterScrolling = false
                            vm.teleprompterOffset = 0
                        }
                        .buttonStyle(StudioSecondaryButtonStyle(minHeight: 38, fullWidth: true))
                    }

                    Toggle("Mirror Text (for Beam-Splitter Glass)", isOn: Binding(
                        get: { vm.activeStudio.teleprompterScript.isMirrored },
                        set: {
                            var s = vm.activeStudio
                            s.teleprompterScript.isMirrored = $0
                            vm.activeStudio = s
                        }
                    ))
                    .toggleStyle(.switch)
                    .font(StudioTheme.bodyFont)
                }

                StudioCard {
                    StudioSectionHeader(title: "Studio Notes", customIcon: .studioNotes)

                    TextEditor(text: Binding(
                        get: { vm.activeStudio.studioNotes.first?.content ?? "" },
                        set: { newContent in
                            var s = vm.activeStudio
                            if s.studioNotes.isEmpty {
                                s.studioNotes.append(StudioNote(title: "Show Notes", content: newContent))
                            } else {
                                s.studioNotes[0].content = newContent
                                s.studioNotes[0].updatedAt = Date()
                            }
                            vm.activeStudio = s
                        }
                    ))
                    .font(.system(size: 15))
                    .frame(height: 170)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Color.black.opacity(0.28))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                StudioCard {
                    StudioSectionHeader(title: "Team Workspace & SSO", customIcon: .teamWorkspace)
                    Text("\(vm.document.workspace.name) • \(vm.document.workspace.seatRole.rawValue.capitalized)")
                        .font(StudioTheme.cardTitleFont)
                    Text("Multi-seat producer handoff & Enterprise SAML/OIDC SSO connect in Phase 5 via Cloudflare D1.")
                        .font(StudioTheme.subtitleFont)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - 5. Multistream Destinations & Audio Mixer Tab

struct DestinationsMixerTabView: View {
    @Bindable var vm: StudioViewModel
    @State private var newName = ""
    @State private var newPlatform: StreamPlatform = .customRTMP
    @State private var newURL = "rtmp://127.0.0.1:1935/live"
    @State private var newKey = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioCard {
                    StudioSectionHeader(title: "Multistream Destinations", customIcon: .goLive, tint: StudioTheme.liveGreen)

                    ForEach(vm.activeStudio.destinations) { dest in
                        let tel = vm.destinationTelemetry[dest.id]
                        let isLive = tel?.state == .live
                        let isConnecting = tel?.state == .connecting

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(isLive ? StudioTheme.liveGreen : (isConnecting ? StudioTheme.amber : Color.gray))
                                    .frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(dest.name)
                                        .font(StudioTheme.cardTitleFont)
                                    Text(dest.platform.displayName)
                                        .font(StudioTheme.subtitleFont)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(isLive || isConnecting ? "Stop" : "Start") {
                                    vm.toggleDestinationLive(dest)
                                }
                                .buttonStyle(
                                    StudioPrimaryButtonStyle(
                                        fill: (isLive || isConnecting) ? StudioTheme.liveRed : StudioTheme.liveGreen,
                                        minHeight: 38
                                    )
                                )
                            }

                            TextField("RTMP / RTMPS Server URL", text: Binding(
                                get: { dest.rtmpURL },
                                set: { vm.updateDestinationURL($0, for: dest.id) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))

                            SecureField("Stream Key", text: Binding(
                                get: { vm.streamKeyDrafts[dest.id] ?? "" },
                                set: { vm.saveStreamKey($0, for: dest) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(StudioTheme.bodyFont)

                            HStack {
                                Toggle("Include in Go Live", isOn: Binding(
                                    get: { dest.isEnabledForGoLive },
                                    set: { vm.setDestinationEnabledForGoLive($0, for: dest.id) }
                                ))
                                .toggleStyle(.switch)
                                .font(StudioTheme.subtitleFont)

                                Spacer()

                                Button(role: .destructive) {
                                    vm.removeDestination(dest.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 14))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove destination")
                            }

                            if let tel, tel.state == .live {
                                Text(String(format: "LIVE • %.0f kbps • %.1f fps • %.1f MB sent", tel.bitrateKbps, tel.fps, Double(tel.bytesSent) / 1_048_576.0))
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(StudioTheme.liveGreen)
                            } else if let tel, tel.state == .connecting {
                                Text("Connecting to RTMP server…")
                                    .font(StudioTheme.subtitleFont)
                                    .foregroundStyle(StudioTheme.amber)
                            } else if let err = tel?.lastError, !err.isEmpty {
                                Text(err)
                                    .font(StudioTheme.subtitleFont)
                                    .foregroundStyle(StudioTheme.liveRed)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                // Add Destination Form
                StudioCard {
                    StudioSectionHeader(title: "Add Destination", systemImage: "plus.circle.fill")

                    Picker("Platform", selection: $newPlatform) {
                        ForEach(StreamPlatform.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .font(StudioTheme.bodyFont)
                    .onChange(of: newPlatform) { _, next in
                        newURL = next.defaultRTMPURL
                    }

                    TextField("Label (e.g. YouTube 2nd Channel)", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .font(StudioTheme.bodyFont)
                    TextField("RTMP / RTMPS URL", text: $newURL)
                        .textFieldStyle(.roundedBorder)
                        .font(StudioTheme.bodyFont)
                    SecureField("Stream Key", text: $newKey)
                        .textFieldStyle(.roundedBorder)
                        .font(StudioTheme.bodyFont)

                    Button("Add RTMP Destination") {
                        vm.addDestination(name: newName, platform: newPlatform, rtmpURL: newURL, streamKey: newKey)
                        newName = ""
                        newKey = ""
                    }
                    .buttonStyle(StudioSecondaryButtonStyle(minHeight: 40, fullWidth: true))
                }

                // Studio Audio Mixer
                StudioCard {
                    StudioSectionHeader(title: "Studio Audio Mixer", customIcon: .audioMixer)

                    HStack(spacing: 12) {
                        Button {
                            vm.isMicMuted.toggle()
                            vm.updateAudioSettings()
                        } label: {
                            StudioIconView(icon: vm.isMicMuted ? .micOff : .micOn, size: 24)
                                .frame(width: 44, height: 44)
                                .background(vm.isMicMuted ? StudioTheme.liveRed.opacity(0.28) : StudioTheme.liveGreen.opacity(0.22))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Host Mic Gain").font(StudioTheme.bodyMediumFont)
                                Spacer()
                                Text("\(Int(vm.micGain * 100))%")
                                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $vm.micGain, in: 0...2.0)
                                .onChange(of: vm.micGain) { _, _ in vm.updateAudioSettings() }
                        }
                    }

                    ProgressView(value: Double(vm.audioMeters.hostMicLevel), total: 1.0)
                        .tint(StudioTheme.liveGreen)
                        .scaleEffect(y: 1.8)

                    Divider().overlay(StudioTheme.hairline)

                    HStack(spacing: 12) {
                        Button {
                            vm.toggleSpeakerMonitoring()
                        } label: {
                            StudioIconView(icon: vm.monitoringEnabled ? .speakerOn : .speakerOff, size: 24)
                                .frame(width: 44, height: 44)
                                .background(vm.monitoringEnabled ? StudioTheme.cyan.opacity(0.22) : StudioTheme.liveRed.opacity(0.28))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(vm.monitoringEnabled ? "Mute Speaker" : "Unmute Speaker")

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Speaker Output").font(StudioTheme.bodyMediumFont)
                                Spacer()
                                Text(vm.monitoringEnabled ? "\(Int(vm.monitoringVolume * 100))%" : "Muted")
                                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                                    .foregroundStyle(vm.monitoringEnabled ? .secondary : StudioTheme.liveRed)
                            }
                            Slider(value: $vm.monitoringVolume, in: 0...1.0)
                                .disabled(!vm.monitoringEnabled)
                                .onChange(of: vm.monitoringVolume) { _, _ in vm.updateAudioSettings() }
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}
