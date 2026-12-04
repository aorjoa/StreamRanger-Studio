import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import Metal
import StreamRangerCore

public struct CompositorSnapshot: Sendable {
    public var orientation: CanvasOrientation
    public var resolution: ResolutionTier
    public var layout: LayoutTemplate
    public var customSlots: [NormalizedRect]
    public var backgroundColorHex: String
    public var participants: [Participant]
    public var branding: BrandingKit
    public var showLogo: Bool
    public var activeBanner: BannerItem?
    public var activeOverlay: OverlayItem?
    public var pinnedComment: UnifiedChatMessage?
    public var liveChatMessages: [UnifiedChatMessage]
    public var liveChatOverlay: LiveChatOverlayConfig
    public var activePoll: LivePoll?
    public var qrCode: QRCodeOverlay

    public init(
        orientation: CanvasOrientation = .landscape,
        resolution: ResolutionTier = .hd1080,
        layout: LayoutTemplate = .solo,
        customSlots: [NormalizedRect] = [],
        backgroundColorHex: String = "#101423",
        participants: [Participant] = [],
        branding: BrandingKit = .default,
        showLogo: Bool = true,
        activeBanner: BannerItem? = nil,
        activeOverlay: OverlayItem? = nil,
        pinnedComment: UnifiedChatMessage? = nil,
        liveChatMessages: [UnifiedChatMessage] = [],
        liveChatOverlay: LiveChatOverlayConfig = LiveChatOverlayConfig(),
        activePoll: LivePoll? = nil,
        qrCode: QRCodeOverlay = QRCodeOverlay()
    ) {
        self.orientation = orientation
        self.resolution = resolution
        self.layout = layout
        self.customSlots = customSlots
        self.backgroundColorHex = backgroundColorHex
        self.participants = participants
        self.branding = branding
        self.showLogo = showLogo
        self.activeBanner = activeBanner
        self.activeOverlay = activeOverlay
        self.pinnedComment = pinnedComment
        self.liveChatMessages = liveChatMessages
        self.liveChatOverlay = liveChatOverlay
        self.activePoll = activePoll
        self.qrCode = qrCode
    }
}

/// Real-time 60fps Metal/CoreImage broadcast compositor producing zero-copy CVPixelBuffers
/// for live MTKView preview, multi-track local recording, and hardware RTMP encoding.
public final class MetalCompositor: @unchecked Sendable {
    public let metalDevice: MTLDevice
    public let ciContext: CIContext

    private let renderQueue = DispatchQueue(label: "com.streamranger.compositor.render", qos: .userInteractive)
    private let stateLock = NSLock()
    private let layoutEngine = LayoutEngine()
    private let filterPipeline = VideoFilterPipeline()
    private let overlayRenderer = OverlayRenderer()

    private var snapshot = CompositorSnapshot()
    private var participantFrames: [UUID: CVPixelBuffer] = [:]
    private var reactions: [ActiveReactionBurst] = []
    private var mediaClipSource: MediaClipSource?
    private var activeMediaParticipantID: UUID?

    private var pixelBufferPool: CVPixelBufferPool?
    private var poolSize: CGSize = .zero
    private var renderTimer: DispatchSourceTimer?
    private var startTime: TimeInterval = ProcessInfo.processInfo.systemUptime

    private var frameConsumers: [UUID: @Sendable (CVPixelBuffer, CMTime, CIImage) -> Void] = [:]
    private var rawTrackConsumers: [UUID: @Sendable (UUID, CVPixelBuffer, CMTime) -> Void] = [:]

    public init() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw NSError(
                domain: "StreamRanger.Metal",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Metal GPU device unavailable."]
            )
        }
        self.metalDevice = device
        self.ciContext = CIContext(mtlDevice: device, options: [
            .cacheIntermediates: false,
            .priorityRequestLow: false
        ])
    }

    public func updateSnapshot(_ newSnapshot: CompositorSnapshot) {
        stateLock.withLock {
            snapshot = newSnapshot
        }
    }

    public func submitFrame(_ pixelBuffer: CVPixelBuffer, for participantID: UUID, pts: CMTime) {
        let consumers = stateLock.withLock { () -> [@Sendable (UUID, CVPixelBuffer, CMTime) -> Void] in
            participantFrames[participantID] = pixelBuffer
            return Array(rawTrackConsumers.values)
        }
        for consumer in consumers {
            consumer(participantID, pixelBuffer, pts)
        }
    }

    public func clearFrame(for participantID: UUID) {
        _ = stateLock.withLock {
            participantFrames.removeValue(forKey: participantID)
        }
    }

    public func attachMediaClip(_ source: MediaClipSource, participantID: UUID) {
        stateLock.withLock {
            mediaClipSource = source
            activeMediaParticipantID = participantID
        }
    }

    public func triggerReaction(_ kind: ReactionEffectKind) {
        let now = ProcessInfo.processInfo.systemUptime - startTime
        stateLock.withLock {
            reactions.append(ActiveReactionBurst(kind: kind, startedAt: now))
            reactions.removeAll { now > $0.startedAt + $0.duration }
        }
    }

    @discardableResult
    public func addFrameConsumer(_ handler: @escaping @Sendable (CVPixelBuffer, CMTime, CIImage) -> Void) -> UUID {
        let id = UUID()
        stateLock.withLock {
            frameConsumers[id] = handler
        }
        return id
    }

    public func removeFrameConsumer(_ id: UUID) {
        _ = stateLock.withLock {
            frameConsumers.removeValue(forKey: id)
        }
    }

    @discardableResult
    public func addRawTrackConsumer(_ handler: @escaping @Sendable (UUID, CVPixelBuffer, CMTime) -> Void) -> UUID {
        let id = UUID()
        stateLock.withLock {
            rawTrackConsumers[id] = handler
        }
        return id
    }

    public func removeRawTrackConsumer(_ id: UUID) {
        _ = stateLock.withLock {
            rawTrackConsumers.removeValue(forKey: id)
        }
    }

    public func start(fps: Double = 30.0) {
        stop()
        startTime = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: renderQueue)
        let interval = DispatchTimeInterval.nanoseconds(Int(1_000_000_000.0 / max(1, fps)))
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            self?.renderTick()
        }
        stateLock.withLock {
            renderTimer = timer
        }
        timer.resume()
    }

    public func stop() {
        let timer = stateLock.withLock { () -> DispatchSourceTimer? in
            let current = renderTimer
            renderTimer = nil
            return current
        }
        timer?.cancel()
    }

    /// Synchronous render entrypoint (used both by the live timer loop and deterministic unit tests).
    public func renderFrame(
        snapshot: CompositorSnapshot,
        frames: [UUID: CVPixelBuffer],
        reactions: [ActiveReactionBurst] = [],
        at elapsedSeconds: TimeInterval
    ) -> (pixelBuffer: CVPixelBuffer, image: CIImage)? {
        let canvasSize = snapshot.orientation.pixelSize(for: snapshot.resolution)
        let canvasRect = CGRect(origin: .zero, size: canvasSize)

        var composite = CIImage(color: CIColor.fromHex(snapshot.backgroundColorHex)).cropped(to: canvasRect)

        let slotFrames = layoutEngine.computeFrames(
            participants: snapshot.participants,
            template: snapshot.layout,
            orientation: snapshot.orientation,
            customSlots: snapshot.customSlots
        ).sorted { $0.zIndex < $1.zIndex }

        let participantMap = Dictionary(uniqueKeysWithValues: snapshot.participants.map { ($0.id, $0) })

        for slot in slotFrames {
            guard let participant = participantMap[slot.participantID] else { continue }
            let topDownRect = slot.rect.pixelRect(in: canvasSize)
            // Convert top-left normalized layout coordinates into CoreImage bottom-left coordinates
            let ciRect = CGRect(
                x: topDownRect.minX,
                y: canvasSize.height - topDownRect.maxY,
                width: topDownRect.width,
                height: topDownRect.height
            )

            let tileImage: CIImage
            if let rawBuffer = frames[participant.id] {
                let filtered = filterPipeline.process(
                    pixelBuffer: rawBuffer,
                    filterSettings: participant.filterSettings,
                    virtualBackground: participant.virtualBackground,
                    time: elapsedSeconds
                )
                tileImage = filtered.aspectFill(into: ciRect)
            } else {
                let placeholder = overlayRenderer.renderParticipantPlaceholder(
                    participant: participant,
                    size: ciRect.size,
                    time: elapsedSeconds
                )
                let withCute = filterPipeline.applyCuteOverlaysToPlaceholder(
                    placeholder,
                    settings: participant.filterSettings,
                    time: elapsedSeconds
                )
                tileImage = withCute.transformed(by: CGAffineTransform(translationX: ciRect.minX, y: ciRect.minY))
            }

            composite = tileImage.composited(over: composite)

            if slot.showsNameTag {
                let tag = overlayRenderer.renderNameTag(
                    for: participant,
                    tileSize: ciRect.size,
                    primaryHex: snapshot.branding.primaryColorHex
                )
                let positionedTag = tag.transformed(by: CGAffineTransform(translationX: ciRect.minX + 14, y: ciRect.minY + 14))
                composite = positionedTag.composited(over: composite)
            }
        }

        // Custom full-frame PNG overlay
        if let overlay = snapshot.activeOverlay, let overlayImage = overlayRenderer.loadOverlay(path: overlay.filePath) {
            let fitted = overlayImage.aspectFill(into: canvasRect)
            composite = fitted.composited(over: composite)
        }

        // Brand logo
        if snapshot.showLogo, let logo = snapshot.branding.logo, let logoImage = overlayRenderer.loadLogo(path: logo.filePath) {
            let targetW = canvasSize.width * CGFloat(logo.scale)
            let aspect = logoImage.extent.height / max(1, logoImage.extent.width)
            let targetH = targetW * aspect
            let targetRect = cornerRect(
                placement: logo.placement,
                itemSize: CGSize(width: targetW, height: targetH),
                canvasSize: canvasSize,
                inset: 34
            )
            let fitted = logoImage.aspectFit(into: targetRect)
            composite = fitted.composited(over: composite)
        }

        // QR Code Overlay
        if snapshot.qrCode.isVisible, let qrCard = overlayRenderer.renderQRCodeCard(snapshot.qrCode, primaryHex: snapshot.branding.primaryColorHex) {
            let targetRect = cornerRect(
                placement: snapshot.qrCode.placement,
                itemSize: qrCard.extent.size,
                canvasSize: canvasSize,
                inset: 32
            )
            let positioned = qrCard.transformed(by: CGAffineTransform(translationX: targetRect.minX, y: targetRect.minY))
            composite = positioned.composited(over: composite)
        }

        // Live Floating Transparent Chat Feed (right or left side of stage)
        if snapshot.liveChatOverlay.isVisible,
           let chatFeedImg = overlayRenderer.renderLiveChatOverlay(
               messages: snapshot.liveChatMessages,
               config: snapshot.liveChatOverlay,
               canvasSize: canvasSize
           ) {
            let isPortrait = canvasSize.height > canvasSize.width
            let sideInset: CGFloat = isPortrait ? 24 : 34
            let x: CGFloat
            switch snapshot.liveChatOverlay.position {
            case .right:
                x = canvasSize.width - chatFeedImg.extent.width - sideInset
            case .left:
                x = sideInset
            }
            let bottomInset: CGFloat
            if snapshot.activeBanner?.style == .ticker {
                bottomInset = isPortrait ? 84 : 74
            } else if snapshot.pinnedComment != nil && isPortrait {
                bottomInset = 178
            } else {
                bottomInset = isPortrait ? 68 : 56
            }
            composite = chatFeedImg
                .transformed(by: CGAffineTransform(translationX: x, y: bottomInset))
                .composited(over: composite)
        }

        // Live Poll Overlay
        if let poll = snapshot.activePoll, poll.isVisibleOnStage {
            let pollImg = overlayRenderer.renderPoll(poll, canvasSize: canvasSize, primaryHex: snapshot.branding.primaryColorHex)
            let x = canvasSize.width - pollImg.extent.width - 36
            let y = (canvasSize.height - pollImg.extent.height) * 0.5
            composite = pollImg.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: composite)
        }

        // Active Banner / Ticker
        if let banner = snapshot.activeBanner {
            let bannerImg = overlayRenderer.renderBanner(banner, canvasSize: canvasSize, branding: snapshot.branding, time: elapsedSeconds)
            let y: CGFloat = banner.style == .ticker ? 0 : 42
            let x: CGFloat = banner.style == .ticker ? 0 : 42
            composite = bannerImg.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: composite)
        }

        // Pinned Viewer Comment (takes highest lower-center priority)
        if let comment = snapshot.pinnedComment {
            let commentImg = overlayRenderer.renderPinnedComment(comment, canvasSize: canvasSize)
            let x = (canvasSize.width - commentImg.extent.width) * 0.5
            let y: CGFloat = snapshot.activeBanner?.style == .ticker ? 64 : 44
            composite = commentImg.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: composite)
        }

        // Reactive Visual Effects
        if let reactionLayer = overlayRenderer.renderReactions(reactions, canvasSize: canvasSize, now: elapsedSeconds) {
            composite = reactionLayer.composited(over: composite)
        }

        composite = composite.cropped(to: canvasRect)

        guard let outputBuffer = dequeuePixelBuffer(size: canvasSize) else {
            return nil
        }

        ciContext.render(composite, to: outputBuffer, bounds: canvasRect, colorSpace: CGColorSpaceCreateDeviceRGB())
        return (outputBuffer, composite)
    }

    private func renderTick() {
        let elapsed = ProcessInfo.processInfo.systemUptime - startTime
        let (snap, currentFrames, currentReactions, consumers, clipSource, clipID) = stateLock.withLock {
            () -> (
                CompositorSnapshot,
                [UUID: CVPixelBuffer],
                [ActiveReactionBurst],
                [@Sendable (CVPixelBuffer, CMTime, CIImage) -> Void],
                MediaClipSource?,
                UUID?
            ) in
            reactions.removeAll { elapsed > $0.startedAt + $0.duration }
            return (
                snapshot,
                participantFrames,
                reactions,
                Array(frameConsumers.values),
                mediaClipSource,
                activeMediaParticipantID
            )
        }

        var mergedFrames = currentFrames
        if let clipSource, let clipID, let clipBuffer = clipSource.copyCurrentPixelBuffer() {
            mergedFrames[clipID] = clipBuffer
        }

        guard let (buffer, ciImage) = renderFrame(
            snapshot: snap,
            frames: mergedFrames,
            reactions: currentReactions,
            at: elapsed
        ) else {
            return
        }

        let pts = CMTime(seconds: elapsed, preferredTimescale: 90_000)
        for consumer in consumers {
            consumer(buffer, pts, ciImage)
        }
    }

    private func cornerRect(
        placement: CornerPlacement,
        itemSize: CGSize,
        canvasSize: CGSize,
        inset: CGFloat
    ) -> CGRect {
        let x: CGFloat
        let y: CGFloat
        switch placement {
        case .topLeft:
            x = inset
            y = canvasSize.height - itemSize.height - inset
        case .topRight:
            x = canvasSize.width - itemSize.width - inset
            y = canvasSize.height - itemSize.height - inset
        case .bottomLeft:
            x = inset
            y = inset
        case .bottomRight:
            x = canvasSize.width - itemSize.width - inset
            y = inset
        }
        return CGRect(x: x, y: y, width: itemSize.width, height: itemSize.height)
    }

    private func dequeuePixelBuffer(size: CGSize) -> CVPixelBuffer? {
        if pixelBufferPool == nil || poolSize != size {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            var newPool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &newPool)
            pixelBufferPool = newPool
            poolSize = size
        }

        guard let pool = pixelBufferPool else { return nil }
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
        return status == kCVReturnSuccess ? pixelBuffer : nil
    }
}
