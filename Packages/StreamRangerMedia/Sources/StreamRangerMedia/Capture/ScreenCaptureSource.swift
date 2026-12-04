import CoreGraphics
@preconcurrency import CoreMedia
@preconcurrency import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit

public struct ShareableTargetInfo: Sendable, Identifiable, Hashable {
    public enum TargetKind: String, Sendable {
        case display
        case window
    }

    public let id: String
    public let title: String
    public let subtitle: String
    public let kind: TargetKind
    public let displayID: CGDirectDisplayID?
    public let windowID: CGWindowID?

    public init(
        id: String,
        title: String,
        subtitle: String,
        kind: TargetKind,
        displayID: CGDirectDisplayID? = nil,
        windowID: CGWindowID? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.displayID = displayID
        self.windowID = windowID
    }
}

public final class ScreenCaptureSource: NSObject, @unchecked Sendable {
    private let videoQueue = DispatchQueue(label: "com.streamranger.screencapture.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.streamranger.screencapture.audio", qos: .userInteractive)
    private let lock = NSLock()
    private var stream: SCStream?
    private var videoHandler: (@Sendable (CVPixelBuffer, CMTime) -> Void)?
    private var audioHandler: (@Sendable (CMSampleBuffer) -> Void)?

    private var pickerObserverInstalled = false
    private var onPickerFilter: (@Sendable (SCContentFilter) -> Void)?
    private var onPickerCancel: (@Sendable () -> Void)?
    private var onPickerError: (@Sendable (Error) -> Void)?

    public override init() {
        super.init()
    }

    public static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public static func availableTargets() async throws -> [ShareableTargetInfo] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var results: [ShareableTargetInfo] = []

        for (index, display) in content.displays.enumerated() {
            results.append(
                ShareableTargetInfo(
                    id: "display-\(display.displayID)",
                    title: "Display \(index + 1)",
                    subtitle: "\(display.width) × \(display.height)",
                    kind: .display,
                    displayID: display.displayID
                )
            )
        }

        for window in content.windows {
            guard let appName = window.owningApplication?.applicationName,
                  let title = window.title,
                  !title.isEmpty,
                  window.frame.width >= 200,
                  window.frame.height >= 150 else {
                continue
            }
            results.append(
                ShareableTargetInfo(
                    id: "window-\(window.windowID)",
                    title: title,
                    subtitle: appName,
                    kind: .window,
                    windowID: window.windowID
                )
            )
        }
        return results
    }

    /// Presents Apple's native macOS Screen/Window sharing picker (`SCContentSharingPicker`).
    /// Selecting a display, window, or app returns a system-authorized `SCContentFilter`
    /// without requiring manual System Settings configuration or app restart.
    @MainActor
    public func presentSystemPicker(
        onFilterPicked: @escaping @Sendable (SCContentFilter) -> Void,
        onCancelled: (@Sendable () -> Void)? = nil,
        onError: (@Sendable (Error) -> Void)? = nil
    ) {
        lock.withLock {
            self.onPickerFilter = onFilterPicked
            self.onPickerCancel = onCancelled
            self.onPickerError = onError
        }

        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleDisplay, .singleWindow, .singleApplication]
        config.allowsChangingSelectedContent = true
        picker.defaultConfiguration = config

        let needsObserver = lock.withLock { () -> Bool in
            if !pickerObserverInstalled {
                pickerObserverInstalled = true
                return true
            }
            return false
        }
        if needsObserver {
            picker.add(self)
        }
        picker.isActive = true

        if let activeStream = lock.withLock({ self.stream }) {
            picker.present(for: activeStream)
        } else {
            picker.present()
        }
    }

    public func start(
        target: ShareableTargetInfo,
        captureAudio: Bool = true,
        onVideoFrame: @escaping @Sendable (CVPixelBuffer, CMTime) -> Void,
        onAudioSample: (@Sendable (CMSampleBuffer) -> Void)? = nil
    ) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let filter: SCContentFilter

        switch target.kind {
        case .display:
            guard let displayID = target.displayID,
                  let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw NSError(domain: "StreamRanger.ScreenCapture", code: -1, userInfo: [NSLocalizedDescriptionKey: "Selected display not found."])
            }
            filter = SCContentFilter(display: display, excludingWindows: [])
        case .window:
            guard let windowID = target.windowID,
                  let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw NSError(domain: "StreamRanger.ScreenCapture", code: -2, userInfo: [NSLocalizedDescriptionKey: "Selected window not found."])
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
        }

        try await start(
            filter: filter,
            captureAudio: captureAudio,
            onVideoFrame: onVideoFrame,
            onAudioSample: onAudioSample
        )
    }

    /// Starts (or seamlessly updates) screen capture using a system-authorized `SCContentFilter`.
    public func start(
        filter: SCContentFilter,
        captureAudio: Bool = true,
        onVideoFrame: @escaping @Sendable (CVPixelBuffer, CMTime) -> Void,
        onAudioSample: (@Sendable (CMSampleBuffer) -> Void)? = nil
    ) async throws {
        // If a stream is already running, update its filter in place cleanly
        if let existing = lock.withLock({ self.stream }) {
            lock.withLock {
                videoHandler = onVideoFrame
                audioHandler = onAudioSample
            }
            let updatedConfig = makeStreamConfiguration(for: filter, captureAudio: captureAudio)
            try await existing.updateContentFilter(filter)
            try? await existing.updateConfiguration(updatedConfig)
            return
        }

        lock.withLock {
            videoHandler = onVideoFrame
            audioHandler = onAudioSample
        }

        do {
            try await startStream(filter: filter, captureAudio: captureAudio)
        } catch {
            // If system audio capture permission isn't granted, fall back cleanly to video-only capture
            if captureAudio {
                try await startStream(filter: filter, captureAudio: false)
            } else {
                throw error
            }
        }
    }

    private func startStream(filter: SCContentFilter, captureAudio: Bool) async throws {
        let config = makeStreamConfiguration(for: filter, captureAudio: captureAudio)
        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        if captureAudio {
            try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await newStream.startCapture()

        lock.withLock {
            stream = newStream
        }
    }

    private func makeStreamConfiguration(for filter: SCContentFilter, captureAudio: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let rawRect = filter.contentRect
        let scale = CGFloat(max(1.0, filter.pointPixelScale))
        let rawW = rawRect.width * scale
        let rawH = rawRect.height * scale

        if rawW >= 64 && rawH >= 64 {
            let maxW: CGFloat = 1920
            let maxH: CGFloat = 1080
            let ratio = min(1.0, min(maxW / rawW, maxH / rawH))
            let evenW = max(64, Int((rawW * ratio) / 2.0) * 2)
            let evenH = max(64, Int((rawH * ratio) / 2.0) * 2)
            config.width = evenW
            config.height = evenH
        } else {
            config.width = 1920
            config.height = 1080
        }

        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.showsCursor = true
        config.capturesAudio = captureAudio
        config.sampleRate = 48_000
        config.channelCount = 2
        return config
    }

    public func stop() async {
        let (activeStream, hadObserver) = lock.withLock { () -> (SCStream?, Bool) in
            let current = stream
            stream = nil
            videoHandler = nil
            audioHandler = nil
            let obs = pickerObserverInstalled
            pickerObserverInstalled = false
            onPickerFilter = nil
            onPickerCancel = nil
            onPickerError = nil
            return (current, obs)
        }
        if let activeStream {
            try? await activeStream.stopCapture()
        }
        if hadObserver {
            await MainActor.run {
                let picker = SCContentSharingPicker.shared
                picker.remove(self)
                picker.isActive = false
            }
        }
    }
}

extension ScreenCaptureSource: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let handler = lock.withLock { videoHandler }
            handler?(pixelBuffer, pts)
        case .audio:
            let handler = lock.withLock { audioHandler }
            handler?(sampleBuffer)
        case .microphone:
            break
        @unknown default:
            break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Handled cleanly by stream owner state if needed
    }
}

extension ScreenCaptureSource: SCContentSharingPickerObserver {
    public func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        let cancelHandler = lock.withLock { onPickerCancel }
        cancelHandler?()
    }

    public func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        let handler = lock.withLock { onPickerFilter }
        handler?(filter)
    }

    public func contentSharingPickerStartDidFailWithError(_ error: Error) {
        let errHandler = lock.withLock { onPickerError }
        errHandler?(error)
    }
}
