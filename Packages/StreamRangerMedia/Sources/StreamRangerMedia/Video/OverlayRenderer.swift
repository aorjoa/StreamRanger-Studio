import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import StreamRangerCore

/// Renders crisp Retina-quality broadcast graphics (participant cards, lower-thirds, tickers,
/// pinned comments, live polls, QR codes, and reaction bursts) as CIImages for Metal compositing.
///
/// Uses 100% thread-safe CoreGraphics + CoreText (no AppKit `NSGraphicsContext` / `NSString.draw`)
/// so it is completely safe to invoke from `MetalCompositor`'s background render queue.
public final class OverlayRenderer: @unchecked Sendable {
    private struct LiveChatCacheKey: Equatable {
        let messageIDs: [UUID]
        let config: LiveChatOverlayConfig
        let width: Int
        let height: Int
    }

    private let cacheLock = NSLock()
    private var cachedLogos: [String: CIImage] = [:]
    private var cachedOverlays: [String: CIImage] = [:]
    private var cachedQRCodes: [String: CIImage] = [:]
    private var cachedLiveChatKey: LiveChatCacheKey?
    private var cachedLiveChatImage: CIImage?

    public init() {}

    // MARK: - Placeholder / Virtual Participant Tile

    public func renderParticipantPlaceholder(
        participant: Participant,
        size: CGSize,
        time: TimeInterval
    ) -> CIImage {
        renderCGImage(size: size) { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let accent = CGColor.fromHex(participant.accentHex)
            let bgTop = CGColor.fromHex("#192038")
            let bgBottom = CGColor.fromHex("#0E1324")

            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [bgTop, bgBottom] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: size.height),
                    end: CGPoint(x: size.width, y: 0),
                    options: []
                )
            }

            // Subtle animated ambient glow ring
            let pulse = 0.5 + 0.5 * sin(time * 2.2 + Double(participant.displayName.count))
            let avatarSize = min(size.width, size.height) * 0.30
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.54)

            ctx.saveGState()
            ctx.setFillColor(accent.withAlpha(0.14 + 0.10 * pulse))
            let glowR = avatarSize * (0.72 + 0.08 * pulse)
            ctx.fillEllipse(in: CGRect(x: center.x - glowR, y: center.y - glowR, width: glowR * 2, height: glowR * 2))

            ctx.setFillColor(accent)
            ctx.fillEllipse(in: CGRect(
                x: center.x - avatarSize * 0.5,
                y: center.y - avatarSize * 0.5,
                width: avatarSize,
                height: avatarSize
            ))
            ctx.restoreGState()

            let initials = participant.displayName
                .components(separatedBy: CharacterSet.letters.inverted)
                .filter { !$0.isEmpty }
                .prefix(2)
                .compactMap { $0.first }
                .map(String.init)
                .joined()
                .uppercased()

            drawText(
                initials.isEmpty ? "SR" : initials,
                in: CGRect(
                    x: center.x - avatarSize * 0.5,
                    y: center.y - avatarSize * 0.28,
                    width: avatarSize,
                    height: avatarSize * 0.56
                ),
                ctx: ctx,
                fontSize: max(18, avatarSize * 0.38),
                weight: .bold,
                color: CGColor.whiteColor,
                alignment: .center
            )

            let subtitle = participant.kind == .screenShare
                ? "Screen Share Ready"
                : "\(participant.roleLabel) • \(participant.isMuted ? "Muted" : "Live Audio")"

            drawText(
                participant.displayName,
                in: CGRect(x: 16, y: center.y - avatarSize * 0.5 - 42, width: rect.width - 32, height: 30),
                ctx: ctx,
                fontSize: max(15, min(26, size.height * 0.055)),
                weight: .semibold,
                color: CGColor.whiteColor,
                alignment: .center
            )

            drawText(
                subtitle,
                in: CGRect(x: 16, y: center.y - avatarSize * 0.5 - 66, width: rect.width - 32, height: 22),
                ctx: ctx,
                fontSize: max(11, min(16, size.height * 0.032)),
                weight: .medium,
                color: CGColor.whiteColor.withAlpha(0.72),
                alignment: .center
            )
        }
    }

    // MARK: - Participant Name Tag Pill

    public func renderNameTag(for participant: Participant, tileSize: CGSize, primaryHex: String) -> CIImage {
        let pillH = max(28, min(40, tileSize.height * 0.095))
        let pillW = min(tileSize.width - 24, max(150, CGFloat(participant.displayName.count) * 11 + 72))
        return renderCGImage(size: CGSize(width: pillW, height: pillH)) { ctx in
            let bounds = CGRect(x: 0, y: 0, width: pillW, height: pillH)
            let path = CGPath(roundedRect: bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(CGColor.blackColor.withAlpha(0.68))
            ctx.fillPath()

            let bar = CGRect(x: 0, y: 0, width: 5, height: pillH)
            ctx.setFillColor(CGColor.fromHex(primaryHex))
            ctx.fill(bar)

            var textOffsetX: CGFloat = 14
            if participant.isMuted {
                // Draw a crisp red muted mic dot indicator instead of emoji
                let dotR: CGFloat = 4.5
                ctx.setFillColor(CGColor.fromHex("#FF453A"))
                ctx.fillEllipse(in: CGRect(x: 13, y: (pillH - dotR * 2) * 0.5, width: dotR * 2, height: dotR * 2))
                textOffsetX = 28
            }

            drawText(
                participant.displayName,
                in: CGRect(x: textOffsetX, y: (pillH - 20) * 0.5, width: pillW - textOffsetX - 8, height: 22),
                ctx: ctx,
                fontSize: max(12, pillH * 0.44),
                weight: .semibold,
                color: CGColor.whiteColor,
                alignment: .left
            )
        }
    }

    // MARK: - Lower Third Banner / Ticker

    public func renderBanner(_ banner: BannerItem, canvasSize: CGSize, branding: BrandingKit, time: TimeInterval) -> CIImage {
        let primary = CGColor.fromHex(branding.primaryColorHex)
        let accent = CGColor.fromHex(branding.accentColorHex)

        switch banner.style {
        case .ticker:
            let barH = max(46, canvasSize.height * 0.052)
            return renderCGImage(size: CGSize(width: canvasSize.width, height: barH)) { ctx in
                ctx.setFillColor(accent.withAlpha(0.92))
                ctx.fill(CGRect(x: 0, y: 0, width: canvasSize.width, height: barH))

                ctx.setFillColor(primary)
                ctx.fill(CGRect(x: 0, y: barH - 3, width: canvasSize.width, height: 3))

                let tickerText = "\(banner.title)    •    \(banner.title)    •    \(banner.title)"
                let speed: CGFloat = 110
                let offset = CGFloat(time * Double(speed)).truncatingRemainder(dividingBy: max(400, canvasSize.width))
                drawText(
                    tickerText,
                    in: CGRect(x: canvasSize.width - offset - canvasSize.width * 0.5, y: (barH - 26) * 0.5, width: canvasSize.width * 3, height: 28),
                    ctx: ctx,
                    fontSize: max(16, barH * 0.44),
                    weight: .bold,
                    color: CGColor.whiteColor,
                    alignment: .left
                )
            }

        case .lowerThird, .minimalTag:
            let cardW = min(canvasSize.width * 0.78, 860)
            let cardH: CGFloat = banner.subtitle.isEmpty ? 66 : 94
            return renderCGImage(size: CGSize(width: cardW, height: cardH)) { ctx in
                let rect = CGRect(x: 0, y: 0, width: cardW, height: cardH)
                let path = CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil)
                ctx.addPath(path)
                ctx.setFillColor(accent.withAlpha(0.92))
                ctx.fillPath()

                ctx.setFillColor(primary)
                ctx.fill(CGRect(x: 0, y: 0, width: 10, height: cardH))

                drawText(
                    banner.title,
                    in: CGRect(x: 26, y: banner.subtitle.isEmpty ? 18 : 44, width: cardW - 44, height: 34),
                    ctx: ctx,
                    fontSize: 24,
                    weight: .bold,
                    color: CGColor.whiteColor,
                    alignment: .left
                )

                if !banner.subtitle.isEmpty {
                    drawText(
                        banner.subtitle,
                        in: CGRect(x: 26, y: 14, width: cardW - 44, height: 26),
                        ctx: ctx,
                        fontSize: 16,
                        weight: .medium,
                        color: CGColor.whiteColor.withAlpha(0.84),
                        alignment: .left
                    )
                }
            }
        }
    }

    // MARK: - Pinned Live Viewer Comment

    public func renderPinnedComment(_ comment: UnifiedChatMessage, canvasSize: CGSize) -> CIImage {
        let cardW = min(canvasSize.width * 0.74, 780)
        let cardH: CGFloat = 114
        let badgeColor = CGColor.fromHex(comment.platform.badgeHex)

        return renderCGImage(size: CGSize(width: cardW, height: cardH)) { ctx in
            let rect = CGRect(x: 0, y: 0, width: cardW, height: cardH)
            let path = CGPath(roundedRect: rect, cornerWidth: 16, cornerHeight: 16, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(CGColor.fromHex("#11172A").withAlpha(0.94))
            ctx.fillPath()

            ctx.setStrokeColor(badgeColor.withAlpha(0.85))
            ctx.setLineWidth(3)
            ctx.addPath(path)
            ctx.strokePath()

            // Platform pill
            let pillRect = CGRect(x: 22, y: cardH - 38, width: 106, height: 24)
            ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: 12, cornerHeight: 12, transform: nil))
            ctx.setFillColor(badgeColor)
            ctx.fillPath()

            drawText(
                comment.platform.displayName.uppercased(),
                in: CGRect(x: 22, y: cardH - 36, width: 106, height: 20),
                ctx: ctx,
                fontSize: 11,
                weight: .heavy,
                color: comment.platform == .kick ? CGColor.blackColor : CGColor.whiteColor,
                alignment: .center
            )

            drawText(
                comment.authorName,
                in: CGRect(x: 138, y: cardH - 39, width: cardW - 160, height: 24),
                ctx: ctx,
                fontSize: 18,
                weight: .bold,
                color: CGColor.whiteColor,
                alignment: .left
            )

            drawText(
                comment.text,
                in: CGRect(x: 22, y: 14, width: cardW - 44, height: 54),
                ctx: ctx,
                fontSize: 20,
                weight: .medium,
                color: CGColor.whiteColor.withAlpha(0.95),
                alignment: .left,
                multiline: true
            )
        }
    }

    // MARK: - Floating Transparent Live Chat Feed (YouTube / Twitch OBS Style)

    /// Renders a live scrolling stack of recent viewer messages (`@handle [badge] message`)
    /// directly over the broadcast canvas using 100% thread-safe CoreText + CoreGraphics.
    /// Cached by message IDs + config + canvas size so 60fps compositing incurs zero CPU overhead between messages.
    public func renderLiveChatOverlay(
        messages: [UnifiedChatMessage],
        config: LiveChatOverlayConfig,
        canvasSize: CGSize
    ) -> CIImage? {
        guard config.isVisible else { return nil }
        let maxCount = max(1, min(14, config.maxMessages))
        let visible = Array(messages.suffix(maxCount))
        guard !visible.isEmpty else { return nil }

        let key = LiveChatCacheKey(
            messageIDs: visible.map(\.id),
            config: config,
            width: Int(canvasSize.width),
            height: Int(canvasSize.height)
        )
        if let cached = cacheLock.withLock({ cachedLiveChatKey == key ? cachedLiveChatImage : nil }) {
            return cached
        }

        let isPortrait = canvasSize.height > canvasSize.width
        let scale = canvasSize.height / 1080.0
        let fontSize = max(16, min(48, CGFloat(config.fontSize) * scale * (isPortrait ? 0.72 : 1.0)))
        let panelW = isPortrait
            ? min(canvasSize.width * 0.86, 760)
            : min(canvasSize.width * 0.36, 700)
        let panelH = isPortrait
            ? min(canvasSize.height * 0.38, 700)
            : min(canvasSize.height * 0.78, 840)
        let padX: CGFloat = config.backdrop == .transparent ? 16 : 20
        let padY: CGFloat = 18
        let textMaxW = max(120, panelW - padX * 2 - (config.backdrop == .glassCards ? 24 : 0))
        let lineSpacing = max(5, fontSize * 0.28)
        let messageGap = max(12, fontSize * (config.backdrop == .glassCards ? 0.62 : 0.54))

        let handleFont = makeSystemCTFont(size: fontSize, weight: .bold)
        let bodyFont = makeSystemCTFont(size: fontSize, weight: .semibold)

        struct PreparedChatRow {
            let lines: [CTLine]
            let lineHeights: [CGFloat]
            let totalHeight: CGFloat
            let badgeX: CGFloat?
            let badgeSeed: Int
            let platform: ChatPlatform
            let showBadge: Bool
        }

        // Prepare wrapped CoreText lines for each visible message
        var prepared: [PreparedChatRow] = []
        prepared.reserveCapacity(visible.count)

        for msg in visible {
            let rawHandle = (msg.authorHandle?.isEmpty == false ? msg.authorHandle! : msg.authorName)
                .replacingOccurrences(of: " ", with: "")
            let handleText = config.showAtPrefix
                ? (rawHandle.hasPrefix("@") ? rawHandle : "@\(rawHandle)")
                : rawHandle

            let handleColor = chatHandleColor(for: msg, style: config.usernameStyle)

            // Use non-breaking spaces to reserve a clean inline slot + breathing gap on both sides of the badge
            let badgeSpacer = config.showBadges ? " \u{00A0}\u{00A0}\u{00A0}\u{00A0}\u{00A0} " : "  "
            let fullString = handleText + badgeSpacer + msg.text

            let attr = CFAttributedStringCreateMutable(kCFAllocatorDefault, 0)!
            CFAttributedStringReplaceString(attr, CFRange(location: 0, length: 0), fullString as CFString)

            let fullNS = fullString as NSString
            let handleLen = (handleText as NSString).length
            let spacerLen = (badgeSpacer as NSString).length
            let bodyStart = handleLen + spacerLen
            let bodyLen = max(0, fullNS.length - bodyStart)

            CFAttributedStringSetAttribute(attr, CFRange(location: 0, length: handleLen), kCTFontAttributeName, handleFont)
            CFAttributedStringSetAttribute(attr, CFRange(location: 0, length: handleLen), kCTForegroundColorAttributeName, handleColor)

            CFAttributedStringSetAttribute(attr, CFRange(location: handleLen, length: spacerLen), kCTFontAttributeName, handleFont)
            CFAttributedStringSetAttribute(attr, CFRange(location: handleLen, length: spacerLen), kCTForegroundColorAttributeName, CGColor.whiteColor.withAlpha(0.0))

            if bodyLen > 0 {
                CFAttributedStringSetAttribute(attr, CFRange(location: bodyStart, length: bodyLen), kCTFontAttributeName, bodyFont)
                CFAttributedStringSetAttribute(attr, CFRange(location: bodyStart, length: bodyLen), kCTForegroundColorAttributeName, CGColor.whiteColor)
            }

            let typesetter = CTTypesetterCreateWithAttributedString(attr)
            var lines: [CTLine] = []
            var lineHeights: [CGFloat] = []
            var offset: CFIndex = 0
            let totalLen = fullNS.length

            while offset < totalLen && lines.count < 4 {
                let count = CTTypesetterSuggestLineBreak(typesetter, offset, Double(textMaxW))
                guard count > 0 else { break }
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                let lh = max(fontSize * 1.24, ceil(ascent + descent + leading + lineSpacing))
                lines.append(line)
                lineHeights.append(lh)
                offset += count
            }

            guard let firstLine = lines.first else { continue }
            var badgeX: CGFloat? = nil
            if config.showBadges {
                let xStart = CTLineGetOffsetForStringIndex(firstLine, handleLen + 1, nil)
                badgeX = xStart
            }

            let cardPadY: CGFloat = config.backdrop == .glassCards ? 14 : 0
            let totalH = lineHeights.reduce(0, +) + cardPadY
            let seed = abs(msg.authorName.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) })
            prepared.append(
                PreparedChatRow(
                    lines: lines,
                    lineHeights: lineHeights,
                    totalHeight: totalH,
                    badgeX: badgeX,
                    badgeSeed: seed,
                    platform: msg.platform,
                    showBadge: config.showBadges
                )
            )
        }

        guard !prepared.isEmpty else { return nil }

        // Stack newest messages from bottom upward, clipping any oldest message that exceeds panelH
        var layoutRows: [(row: PreparedChatRow, bottomY: CGFloat)] = []
        var cursorY = padY
        for row in prepared.reversed() {
            if cursorY + row.totalHeight > panelH - padY && !layoutRows.isEmpty {
                break
            }
            layoutRows.append((row, cursorY))
            cursorY += row.totalHeight + messageGap
        }
        // Reverse back to top-to-bottom draw order
        layoutRows.reverse()

        let actualHeight = min(panelH, cursorY + padY * 0.5)
        let rendered = renderCGImage(size: CGSize(width: panelW, height: actualHeight)) { ctx in
            // Optional Soft Scrim backdrop (smooth fade from right/left edge)
            if config.backdrop == .softGradient {
                let colors: [CGColor] = config.position == .right
                    ? [CGColor.blackColor.withAlpha(0.0), CGColor.blackColor.withAlpha(0.52)]
                    : [CGColor.blackColor.withAlpha(0.52), CGColor.blackColor.withAlpha(0.0)]
                if let grad = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colors as CFArray,
                    locations: [0, 1]
                ) {
                    let bgPath = CGPath(roundedRect: CGRect(x: 0, y: 0, width: panelW, height: actualHeight), cornerWidth: 20, cornerHeight: 20, transform: nil)
                    ctx.saveGState()
                    ctx.addPath(bgPath)
                    ctx.clip()
                    ctx.drawLinearGradient(
                        grad,
                        start: CGPoint(x: 0, y: actualHeight * 0.5),
                        end: CGPoint(x: panelW, y: actualHeight * 0.5),
                        options: []
                    )
                    ctx.restoreGState()
                }
            }

            let rowCount = layoutRows.count
            for (index, item) in layoutRows.enumerated() {
                let row = item.row
                let rowBottom = item.bottomY
                // Subtle fade on the oldest top message when stack has 5+ items
                let rowAlpha: CGFloat = (rowCount >= 5 && index == 0) ? 0.72 : 1.0

                ctx.saveGState()
                ctx.setAlpha(rowAlpha)

                let textOriginX: CGFloat
                let cardInsetY: CGFloat
                if config.backdrop == .glassCards {
                    let pillRect = CGRect(x: padX - 6, y: rowBottom, width: panelW - (padX - 6) * 2, height: row.totalHeight)
                    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
                    ctx.addPath(pillPath)
                    ctx.setFillColor(CGColor.fromHex("#0D1220").withAlpha(0.70))
                    ctx.fillPath()
                    ctx.setStrokeColor(CGColor.whiteColor.withAlpha(0.12))
                    ctx.setLineWidth(1.2)
                    ctx.addPath(pillPath)
                    ctx.strokePath()
                    textOriginX = padX + 8
                    cardInsetY = 7
                } else {
                    textOriginX = padX
                    cardInsetY = 0
                }

                // Crisp dark broadcast shadow so white Thai/English text pops over any live camera scene
                ctx.setShadow(
                    offset: CGSize(width: 0, height: -2),
                    blur: config.backdrop == .transparent ? 5.5 : 3.0,
                    color: CGColor.blackColor.withAlpha(0.95)
                )

                var lineTopY = rowBottom + row.totalHeight - cardInsetY
                for (lineIdx, line) in row.lines.enumerated() {
                    let lh = row.lineHeights[lineIdx]
                    var ascent: CGFloat = 0
                    var descent: CGFloat = 0
                    var leading: CGFloat = 0
                    CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

                    let baselineY = lineTopY - ascent - lineSpacing * 0.25
                    ctx.textMatrix = .identity

                    // Subtle dark shadow pass for extra crispness over bright backgrounds
                    if config.backdrop == .transparent {
                        ctx.saveGState()
                        ctx.setShadow(offset: CGSize(width: 1.2, height: -1.2), blur: 2.2, color: CGColor.blackColor.withAlpha(0.92))
                        ctx.textPosition = CGPoint(x: textOriginX, y: baselineY)
                        CTLineDraw(line, ctx)
                        ctx.restoreGState()
                    }

                    ctx.textPosition = CGPoint(x: textOriginX, y: baselineY)
                    CTLineDraw(line, ctx)

                    // Draw crisp mini membership / platform badge inline right after @handle on line 0
                    if lineIdx == 0, row.showBadge, let bx = row.badgeX {
                        let badgeSize = fontSize * 0.82
                        let badgeRect = CGRect(
                            x: textOriginX + bx + fontSize * 0.08,
                            y: baselineY - descent * 0.25 + (ascent - badgeSize) * 0.45,
                            width: badgeSize * 1.12,
                            height: badgeSize * 0.88
                        )
                        drawChatMemberBadge(ctx: ctx, rect: badgeRect, platform: row.platform, seed: row.badgeSeed)
                    }

                    lineTopY -= lh
                }

                ctx.restoreGState()
            }
        }

        cacheLock.withLock {
            cachedLiveChatKey = key
            cachedLiveChatImage = rendered
        }
        return rendered
    }

    private func chatHandleColor(for msg: UnifiedChatMessage, style: ChatUsernameStyle) -> CGColor {
        switch style {
        case .memberGreen:
            // Classic YouTube Member vibrant lime-green (@handle)
            return CGColor.fromHex("#4CE052")
        case .platformColor:
            switch msg.platform {
            case .youtube: return CGColor.fromHex("#FF6B6B")
            case .kick: return CGColor.fromHex("#53FC18")
            case .linkedin: return CGColor.fromHex("#60B5FF")
            case .simulated, .custom: return CGColor.fromHex("#4CE052")
            }
        case .colorful:
            let palette = [
                "#4CE052", "#5CE1E6", "#F9CE63", "#FF85A1",
                "#A78BFA", "#FF9F68", "#6CE5B1", "#7DD3FC"
            ]
            let idx = abs(msg.authorName.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }) % palette.count
            return CGColor.fromHex(palette[idx])
        }
    }

    /// Draws a crisp mini vector membership / channel card badge inline beside `@handle` (pure CoreGraphics).
    private func drawChatMemberBadge(ctx: CGContext, rect: CGRect, platform: ChatPlatform, seed: Int) {
        ctx.saveGState()
        let corner = max(3, rect.height * 0.22)
        let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        // Pick crisp membership card tier accent (teal, crimson, gold, ice-blue) matching YouTube Live badges
        let badgeFill: CGColor
        let stripeColor: CGColor
        switch seed % 4 {
        case 0:
            badgeFill = CGColor.fromHex("#38BDF8")
            stripeColor = CGColor.fromHex("#F9CE63")
        case 1:
            badgeFill = CGColor.fromHex("#E84A5F")
            stripeColor = CGColor.fromHex("#FFE4E6")
        case 2:
            badgeFill = CGColor.fromHex("#F59E0B")
            stripeColor = CGColor.fromHex("#FEF3C7")
        default:
            badgeFill = CGColor.fromHex("#34D399")
            stripeColor = CGColor.fromHex("#ECFDF5")
        }

        ctx.addPath(path)
        ctx.setFillColor(badgeFill)
        ctx.fillPath()

        // Mini horizontal shimmer stripe + emblem dot inside card badge
        ctx.setFillColor(stripeColor.withAlpha(0.92))
        ctx.fill(CGRect(
            x: rect.minX + rect.width * 0.14,
            y: rect.maxY - rect.height * 0.36,
            width: rect.width * 0.72,
            height: max(2, rect.height * 0.16)
        ))

        let dotR = max(2, rect.height * 0.15)
        ctx.fillEllipse(in: CGRect(
            x: rect.maxX - rect.width * 0.36,
            y: rect.minY + rect.height * 0.16,
            width: dotR * 2,
            height: dotR * 2
        ))

        ctx.restoreGState()
    }

    // MARK: - Live Poll Overlay

    public func renderPoll(_ poll: LivePoll, canvasSize: CGSize, primaryHex: String) -> CIImage {
        let cardW = min(canvasSize.width * 0.44, 480)
        let rowH: CGFloat = 44
        let cardH = 88 + CGFloat(poll.options.count) * (rowH + 10)
        let primary = CGColor.fromHex(primaryHex)
        let total = max(1, poll.totalVotes)

        return renderCGImage(size: CGSize(width: cardW, height: cardH)) { ctx in
            let rect = CGRect(x: 0, y: 0, width: cardW, height: cardH)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 18, cornerHeight: 18, transform: nil))
            ctx.setFillColor(CGColor.fromHex("#11172A").withAlpha(0.92))
            ctx.fillPath()

            drawText(
                "LIVE POLL • \(poll.totalVotes) VOTES",
                in: CGRect(x: 20, y: cardH - 30, width: cardW - 40, height: 18),
                ctx: ctx,
                fontSize: 12,
                weight: .heavy,
                color: primary,
                alignment: .left
            )

            drawText(
                poll.question,
                in: CGRect(x: 20, y: cardH - 64, width: cardW - 40, height: 30),
                ctx: ctx,
                fontSize: 20,
                weight: .bold,
                color: CGColor.whiteColor,
                alignment: .left
            )

            for (index, option) in poll.options.enumerated() {
                let y = cardH - 76 - CGFloat(index + 1) * (rowH + 10) + 10
                let barRect = CGRect(x: 20, y: y, width: cardW - 40, height: rowH)
                ctx.addPath(CGPath(roundedRect: barRect, cornerWidth: 10, cornerHeight: 10, transform: nil))
                ctx.setFillColor(CGColor.whiteColor.withAlpha(0.10))
                ctx.fillPath()

                let fraction = poll.totalVotes == 0 ? 0 : CGFloat(option.votes) / CGFloat(total)
                if fraction > 0.01 {
                    let fillRect = CGRect(x: 20, y: y, width: (cardW - 40) * fraction, height: rowH)
                    ctx.addPath(CGPath(roundedRect: fillRect, cornerWidth: 10, cornerHeight: 10, transform: nil))
                    ctx.setFillColor(primary.withAlpha(0.75))
                    ctx.fillPath()
                }

                let pct = poll.totalVotes == 0 ? 0 : Int(round(Double(option.votes) / Double(total) * 100))
                drawText(
                    option.label,
                    in: CGRect(x: 32, y: y + 10, width: cardW - 120, height: 24),
                    ctx: ctx,
                    fontSize: 16,
                    weight: .semibold,
                    color: CGColor.whiteColor,
                    alignment: .left
                )
                drawText(
                    "\(pct)%",
                    in: CGRect(x: cardW - 92, y: y + 10, width: 62, height: 24),
                    ctx: ctx,
                    fontSize: 16,
                    weight: .bold,
                    color: CGColor.whiteColor,
                    alignment: .right
                )
            }
        }
    }

    // MARK: - QR Code Overlay

    public func renderQRCodeCard(_ qr: QRCodeOverlay, primaryHex: String) -> CIImage? {
        guard !qr.urlString.isEmpty else { return nil }
        let qrCI: CIImage
        if let cached = cacheLock.withLock({ cachedQRCodes[qr.urlString] }) {
            qrCI = cached
        } else {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(qr.urlString.utf8)
            filter.correctionLevel = "M"
            guard let raw = filter.outputImage else { return nil }
            let scaled = raw.transformed(by: CGAffineTransform(scaleX: 7, y: 7))
            cacheLock.withLock { cachedQRCodes[qr.urlString] = scaled }
            qrCI = scaled
        }

        let cardW: CGFloat = 196
        let cardH: CGFloat = 236
        let bgCard = renderCGImage(size: CGSize(width: cardW, height: cardH)) { ctx in
            let rect = CGRect(x: 0, y: 0, width: cardW, height: cardH)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 18, cornerHeight: 18, transform: nil))
            ctx.setFillColor(CGColor.whiteColor.withAlpha(0.96))
            ctx.fillPath()

            let bannerRect = CGRect(x: 0, y: 0, width: cardW, height: 42)
            ctx.setFillColor(CGColor.fromHex(primaryHex))
            ctx.fill(bannerRect)

            drawText(
                qr.caption.isEmpty ? "Scan QR" : qr.caption,
                in: CGRect(x: 10, y: 10, width: cardW - 20, height: 22),
                ctx: ctx,
                fontSize: 15,
                weight: .bold,
                color: CGColor.whiteColor,
                alignment: .center
            )
        }

        let qrTarget = CGRect(x: 18, y: 54, width: 160, height: 160)
        let positionedQR = qrCI.aspectFit(into: qrTarget)
        return positionedQR.composited(over: bgCard)
    }

    // MARK: - Reaction Bursts ("Vibrant the Call") — Pure Vector CoreGraphics

    public func renderReactions(_ reactions: [ActiveReactionBurst], canvasSize: CGSize, now: TimeInterval) -> CIImage? {
        let active = reactions.filter { now >= $0.startedAt && now <= $0.startedAt + $0.duration }
        guard !active.isEmpty else { return nil }

        let confettiColors: [CGColor] = [
            CGColor.fromHex("#E8644B"),
            CGColor.fromHex("#F9CE63"),
            CGColor.fromHex("#4BB3D4"),
            CGColor.fromHex("#FF7EB6"),
            CGColor.fromHex("#6CE5B1"),
            CGColor.fromHex("#A78BFA")
        ]

        return renderCGImage(size: canvasSize) { ctx in
            for burst in active {
                let progress = max(0, min(1, (now - burst.startedAt) / burst.duration))
                let alpha = CGFloat(1.0 - pow(progress, 2.2))

                if burst.kind == .spotlightFlash {
                    let flashAlpha = max(0, 0.32 * (1.0 - progress * 3.0))
                    ctx.setFillColor(CGColor.whiteColor.withAlpha(flashAlpha))
                    ctx.fill(CGRect(origin: .zero, size: canvasSize))
                }

                let particleCount = burst.kind == .confetti ? 28 : 18
                for idx in 0..<particleCount {
                    let seed = Double(idx * 37 + (burst.id.hashValue & 0xFF))
                    let startX = canvasSize.width * CGFloat(0.06 + 0.88 * abs(sin(seed * 1.7)))
                    let sway = sin(progress * 7.5 + seed) * 38.0
                    let y: CGFloat
                    if burst.kind == .confetti {
                        y = canvasSize.height * CGFloat(1.05 - progress * (1.1 + 0.35 * abs(cos(seed))))
                    } else {
                        y = canvasSize.height * CGFloat(0.08 + progress * (0.85 + 0.25 * abs(cos(seed))))
                    }
                    let cx = startX + CGFloat(sway)
                    let size = CGFloat(22 + (idx % 4) * 8)
                    let angle = CGFloat(progress * 5.0 + seed)

                    switch burst.kind {
                    case .confetti:
                        let color = confettiColors[idx % confettiColors.count].withAlpha(alpha)
                        drawConfettiPiece(ctx: ctx, center: CGPoint(x: cx, y: y), size: size, angle: angle, isCircle: idx % 3 == 0, color: color)
                    case .applauseSpark:
                        let sparkColor = (idx % 2 == 0 ? CGColor.fromHex("#F9CE63") : CGColor.fromHex("#C5ECF7")).withAlpha(alpha)
                        let pulseScale = CGFloat(0.75 + 0.35 * abs(sin(progress * 10.0 + seed)))
                        drawFourPointSparkle(ctx: ctx, center: CGPoint(x: cx, y: y), radius: size * 0.68 * pulseScale, rotation: angle * 0.3, color: sparkColor)
                    case .fireBurst:
                        drawFlame(ctx: ctx, center: CGPoint(x: cx, y: y), size: size * 1.15, sway: CGFloat(sin(progress * 14 + seed) * 0.16), alpha: alpha)
                    case .heartFloat:
                        let heartColor = (idx % 2 == 0 ? CGColor.fromHex("#FF5F8D") : CGColor.fromHex("#E8644B")).withAlpha(alpha)
                        drawHeart(ctx: ctx, center: CGPoint(x: cx, y: y), size: size * 1.05, rotation: CGFloat(sin(progress * 4 + seed) * 0.22), color: heartColor)
                    case .spotlightFlash:
                        drawLightningBolt(ctx: ctx, center: CGPoint(x: cx, y: y), size: size * 1.15, alpha: alpha)
                    }
                }
            }
        }
    }

    // MARK: - Image File Cache (Logo & Custom Overlays)

    public func loadLogo(path: String) -> CIImage? {
        if let cached = cacheLock.withLock({ cachedLogos[path] }) { return cached }
        guard let image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        cacheLock.withLock { cachedLogos[path] = image }
        return image
    }

    public func loadOverlay(path: String) -> CIImage? {
        if let cached = cacheLock.withLock({ cachedOverlays[path] }) { return cached }
        guard let image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        cacheLock.withLock { cachedOverlays[path] = image }
        return image
    }

    // MARK: - Pure CoreGraphics Vector Reaction Shapes

    private func drawConfettiPiece(ctx: CGContext, center: CGPoint, size: CGFloat, angle: CGFloat, isCircle: Bool, color: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        ctx.setFillColor(color)
        if isCircle {
            let r = size * 0.34
            ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        } else {
            let w = size * 0.78
            let h = size * 0.34
            let rect = CGRect(x: -w * 0.5, y: -h * 0.5, width: w, height: h)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil))
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    private func drawFourPointSparkle(ctx: CGContext, center: CGPoint, radius: CGFloat, rotation: CGFloat, color: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: rotation)

        let path = CGMutablePath()
        let inner = radius * 0.24
        path.move(to: CGPoint(x: 0, y: radius))
        path.addQuadCurve(to: CGPoint(x: radius, y: 0), control: CGPoint(x: inner, y: inner))
        path.addQuadCurve(to: CGPoint(x: 0, y: -radius), control: CGPoint(x: inner, y: -inner))
        path.addQuadCurve(to: CGPoint(x: -radius, y: 0), control: CGPoint(x: -inner, y: -inner))
        path.addQuadCurve(to: CGPoint(x: 0, y: radius), control: CGPoint(x: -inner, y: inner))
        path.closeSubpath()

        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath()

        // Bright white center glint
        let coreR = radius * 0.22
        ctx.setFillColor(CGColor.whiteColor.withAlpha(color.alpha * 0.9))
        ctx.fillEllipse(in: CGRect(x: -coreR, y: -coreR, width: coreR * 2, height: coreR * 2))
        ctx.restoreGState()
    }

    private func drawFlame(ctx: CGContext, center: CGPoint, size: CGFloat, sway: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: sway)

        let r = size * 0.55
        // Outer coral-red flame
        let outer = CGMutablePath()
        outer.move(to: CGPoint(x: 0, y: -r * 0.7))
        outer.addCurve(
            to: CGPoint(x: 0, y: r * 1.15),
            control1: CGPoint(x: r * 0.95, y: -r * 0.4),
            control2: CGPoint(x: r * 0.65, y: r * 0.55)
        )
        outer.addCurve(
            to: CGPoint(x: 0, y: -r * 0.7),
            control1: CGPoint(x: -r * 0.65, y: r * 0.55),
            control2: CGPoint(x: -r * 0.95, y: -r * 0.4)
        )
        outer.closeSubpath()
        ctx.addPath(outer)
        ctx.setFillColor(CGColor.fromHex("#E8644B").withAlpha(alpha))
        ctx.fillPath()

        // Inner warm golden core
        let innerR = r * 0.58
        let inner = CGMutablePath()
        inner.move(to: CGPoint(x: 0, y: -innerR * 0.75))
        inner.addCurve(
            to: CGPoint(x: 0, y: innerR * 0.95),
            control1: CGPoint(x: innerR * 0.85, y: -innerR * 0.35),
            control2: CGPoint(x: innerR * 0.55, y: innerR * 0.45)
        )
        inner.addCurve(
            to: CGPoint(x: 0, y: -innerR * 0.75),
            control1: CGPoint(x: -innerR * 0.55, y: innerR * 0.45),
            control2: CGPoint(x: -innerR * 0.85, y: -innerR * 0.35)
        )
        inner.closeSubpath()
        ctx.addPath(inner)
        ctx.setFillColor(CGColor.fromHex("#F9CE63").withAlpha(alpha))
        ctx.fillPath()

        ctx.restoreGState()
    }

    private func drawHeart(ctx: CGContext, center: CGPoint, size: CGFloat, rotation: CGFloat, color: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: rotation)

        let r = size * 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -r * 0.82))
        path.addCurve(
            to: CGPoint(x: r, y: r * 0.25),
            control1: CGPoint(x: r * 0.62, y: -r * 0.42),
            control2: CGPoint(x: r, y: -r * 0.08)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: r * 0.46),
            control1: CGPoint(x: r, y: r * 0.82),
            control2: CGPoint(x: r * 0.28, y: r * 0.92)
        )
        path.addCurve(
            to: CGPoint(x: -r, y: r * 0.25),
            control1: CGPoint(x: -r * 0.28, y: r * 0.92),
            control2: CGPoint(x: -r, y: r * 0.82)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: -r * 0.82),
            control1: CGPoint(x: -r, y: -r * 0.08),
            control2: CGPoint(x: -r * 0.62, y: -r * 0.42)
        )
        path.closeSubpath()

        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawLightningBolt(ctx: CGContext, center: CGPoint, size: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)

        let s = size * 0.58
        let path = CGMutablePath()
        path.move(to: CGPoint(x: s * 0.12, y: s))
        path.addLine(to: CGPoint(x: -s * 0.52, y: -s * 0.04))
        path.addLine(to: CGPoint(x: -s * 0.04, y: -s * 0.04))
        path.addLine(to: CGPoint(x: -s * 0.22, y: -s))
        path.addLine(to: CGPoint(x: s * 0.54, y: s * 0.08))
        path.addLine(to: CGPoint(x: s * 0.04, y: s * 0.08))
        path.closeSubpath()

        ctx.addPath(path)
        ctx.setFillColor(CGColor.fromHex("#F9CE63").withAlpha(alpha))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // MARK: - Thread-Safe CoreGraphics + CoreText Helpers

    private func renderCGImage(size: CGSize, draw: (CGContext) -> Void) -> CIImage {
        let width = max(1, Int(ceil(size.width)))
        let height = max(1, Int(ceil(size.height)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return CIImage.empty()
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)

        draw(ctx)

        guard let cgImage = ctx.makeImage() else { return CIImage.empty() }
        return CIImage(cgImage: cgImage)
    }

    private enum TextWeight {
        case medium
        case semibold
        case bold
        case heavy

        var ctWeight: CGFloat {
            switch self {
            case .medium: return 0.23
            case .semibold: return 0.30
            case .bold: return 0.40
            case .heavy: return 0.56
            }
        }
    }

    private func makeSystemCTFont(size: CGFloat, weight: TextWeight) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        let traits: [CFString: Any] = [kCTFontWeightTrait: weight.ctWeight]
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: CTFontCopyFamilyName(base),
            kCTFontTraitsAttribute: traits
        ] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    private func drawText(
        _ text: String,
        in rect: CGRect,
        ctx: CGContext,
        fontSize: CGFloat,
        weight: TextWeight,
        color: CGColor,
        alignment: CTTextAlignment,
        multiline: Bool = false
    ) {
        guard !text.isEmpty, rect.width > 1, rect.height > 1 else { return }

        let font = makeSystemCTFont(size: fontSize, weight: weight)
        var align = alignment
        var lineBreak: CTLineBreakMode = multiline ? .byWordWrapping : .byTruncatingTail

        let paragraphStyle: CTParagraphStyle = withUnsafeBytes(of: &align) { alignPtr in
            withUnsafeBytes(of: &lineBreak) { lineBreakPtr in
                let settings: [CTParagraphStyleSetting] = [
                    CTParagraphStyleSetting(
                        spec: .alignment,
                        valueSize: MemoryLayout<CTTextAlignment>.size,
                        value: alignPtr.baseAddress!
                    ),
                    CTParagraphStyleSetting(
                        spec: .lineBreakMode,
                        valueSize: MemoryLayout<CTLineBreakMode>.size,
                        value: lineBreakPtr.baseAddress!
                    )
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }

        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color,
            kCTParagraphStyleAttributeName: paragraphStyle
        ]
        guard let attrString = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary) else {
            return
        }

        ctx.saveGState()
        ctx.textMatrix = .identity

        if multiline {
            let framesetter = CTFramesetterCreateWithAttributedString(attrString)
            let path = CGPath(rect: rect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
            CTFrameDraw(frame, ctx)
        } else {
            let fullLine = CTLineCreateWithAttributedString(attrString)
            let truncTokenAttr = CFAttributedStringCreate(kCFAllocatorDefault, "…" as CFString, attrs as CFDictionary)
            let truncToken = truncTokenAttr.map { CTLineCreateWithAttributedString($0) }
            let line = CTLineCreateTruncatedLine(fullLine, Double(rect.width), .end, truncToken) ?? fullLine

            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

            let x: CGFloat
            switch alignment {
            case .center:
                x = rect.minX + max(0, (rect.width - lineWidth) * 0.5)
            case .right:
                x = rect.maxX - min(rect.width, lineWidth)
            default:
                x = rect.minX
            }
            let y = rect.minY + (rect.height - (ascent - descent)) * 0.5
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }

        ctx.restoreGState()
    }
}

private extension CGColor {
    static let whiteColor = CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [1, 1, 1, 1])!
    static let blackColor = CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [0, 0, 0, 1])!

    func withAlpha(_ alpha: CGFloat) -> CGColor {
        copy(alpha: max(0, min(1, alpha))) ?? self
    }

    static func fromHex(_ hex: String) -> CGColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        if cleaned.count == 6 {
            let r = CGFloat((int >> 16) & 0xFF) / 255.0
            let g = CGFloat((int >> 8) & 0xFF) / 255.0
            let b = CGFloat(int & 0xFF) / 255.0
            return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, 1.0])!
        }
        return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [0.12, 0.16, 0.28, 1.0])!
    }
}
