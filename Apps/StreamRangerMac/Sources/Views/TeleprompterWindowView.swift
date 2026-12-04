import StreamRangerCore
import SwiftUI

struct TeleprompterWindowView: View {
    @Bindable var vm: StudioViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    vm.isTeleprompterScrolling.toggle()
                } label: {
                    Label(
                        vm.isTeleprompterScrolling ? "Pause" : "Scroll",
                        systemImage: vm.isTeleprompterScrolling ? "pause.fill" : "play.fill"
                    )
                }
                .buttonStyle(StudioPrimaryButtonStyle(fill: StudioTheme.coral, minHeight: 38))

                Button("Reset") {
                    vm.isTeleprompterScrolling = false
                    vm.teleprompterOffset = 0
                }
                .buttonStyle(StudioSecondaryButtonStyle(minHeight: 38))

                HStack(spacing: 6) {
                    Text("Speed").font(StudioTheme.bodyMediumFont).foregroundStyle(.secondary)
                    Slider(value: Binding(
                        get: { vm.activeStudio.teleprompterScript.wordsPerMinute },
                        set: {
                            var s = vm.activeStudio
                            s.teleprompterScript.wordsPerMinute = $0
                            vm.activeStudio = s
                        }
                    ), in: 40...260)
                    .frame(width: 110)
                }

                HStack(spacing: 6) {
                    Text("Size").font(StudioTheme.bodyMediumFont).foregroundStyle(.secondary)
                    Slider(value: Binding(
                        get: { vm.activeStudio.teleprompterScript.fontSize },
                        set: {
                            var s = vm.activeStudio
                            s.teleprompterScript.fontSize = $0
                            vm.activeStudio = s
                        }
                    ), in: 22...58)
                    .frame(width: 110)
                }

                Spacer()

                Toggle("Mirror", isOn: Binding(
                    get: { vm.activeStudio.teleprompterScript.isMirrored },
                    set: {
                        var s = vm.activeStudio
                        s.teleprompterScript.isMirrored = $0
                        vm.activeStudio = s
                    }
                ))
                .toggleStyle(.switch)
                .font(StudioTheme.bodyMediumFont)
            }
            .padding(14)
            .background(Color.black.opacity(0.88))

            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !vm.isTeleprompterScrolling)) { _ in
                GeometryReader { geo in
                    ZStack(alignment: .top) {
                        ScrollView(.vertical, showsIndicators: false) {
                            Text(vm.activeStudio.teleprompterScript.body)
                                .font(.system(size: max(22, vm.activeStudio.teleprompterScript.fontSize), weight: .semibold))
                                .lineSpacing(12)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 34)
                                .padding(.top, 42)
                                .padding(.bottom, geo.size.height)
                                .offset(y: -vm.teleprompterOffset)
                        }
                        .scaleEffect(x: vm.activeStudio.teleprompterScript.isMirrored ? -1 : 1, y: 1)

                        // High-visibility center eye-line reading guide
                        Rectangle()
                            .fill(StudioTheme.coral.opacity(0.45))
                            .frame(height: 3)
                            .padding(.top, 64)
                    }
                    .task(id: vm.isTeleprompterScrolling) {
                        while vm.isTeleprompterScrolling && !Task.isCancelled {
                            let pxPerSec = vm.activeStudio.teleprompterScript.wordsPerMinute * 0.42
                            vm.teleprompterOffset += CGFloat(pxPerSec / 60.0)
                            try? await Task.sleep(nanoseconds: 16_666_667)
                        }
                    }
                }
            }
            .background(Color.black.opacity(0.94))
        }
    }
}

struct StudioSettingsView: View {
    @Bindable var vm: StudioViewModel

    var body: some View {
        Form {
            Section("Camera & Video") {
                Picker("Active Host Camera", selection: Binding(
                    get: { vm.selectedCameraID ?? "" },
                    set: { vm.startHostCamera(deviceID: $0.isEmpty ? nil : $0) }
                )) {
                    ForEach(vm.availableCameras) { cam in
                        Text(cam.name).tag(cam.id)
                    }
                }

                Picker("Studio Canvas Resolution", selection: Binding(
                    get: { vm.activeStudio.resolution },
                    set: {
                        var s = vm.activeStudio
                        s.resolution = $0
                        vm.activeStudio = s
                    }
                )) {
                    ForEach(ResolutionTier.allCases) { tier in
                        Text(tier.displayName).tag(tier)
                    }
                }
            }

            Section("Local Multi-Track Recording (Up to 4K UHD)") {
                Picker("Recording Resolution", selection: $vm.recordingConfig.resolution) {
                    ForEach(ResolutionTier.allCases) { tier in
                        Text(tier.displayName).tag(tier)
                    }
                }
                Picker("Video Codec", selection: $vm.recordingConfig.codec) {
                    ForEach(RecordingVideoCodec.allCases) { codec in
                        Text(codec.displayName).tag(codec)
                    }
                }
                Toggle("Separate Isolated Video Track per Participant", isOn: $vm.recordingConfig.recordSeparateVideoTracks)
                Toggle("Uncompressed 48kHz 24-bit WAV Audio Stems", isOn: $vm.recordingConfig.recordUncompressedAudioStems)
            }
        }
        .formStyle(.grouped)
        .font(StudioTheme.bodyFont)
        .padding(16)
    }
}
