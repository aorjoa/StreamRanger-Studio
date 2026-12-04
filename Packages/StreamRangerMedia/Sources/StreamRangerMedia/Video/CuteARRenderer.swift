import AppKit
import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import StreamRangerCore
import Vision

public struct SmoothedFacePose: Sendable {
    public var boundingBox: CGRect // Vision normalized bottom-left coordinates (0...1)
    public var leftEyeCenter: CGPoint?
    public var rightEyeCenter: CGPoint?
    public var rollRadians: CGFloat
    public var lastSeenTime: TimeInterval
}

/// Real-time Apple Vision face tracker + crisp vector Kawaii / มุ้งมิ้ง AR renderer
/// (Cat Ears, Bunny Ears, Sakura Crown, Heart Crown, Angel Halo, Star Glasses, Rosy Blush,
/// and animated pastel camera frames).
public final class CuteARRenderer: @unchecked Sendable {
    private let faceRequest = VNDetectFaceLandmarksRequest()
    private let sequenceHandler = VNSequenceRequestHandler()
    private var smoothedFace: SmoothedFacePose?
    private var frameCounter: Int = 0

    public init() {}

    public func renderCuteOverlays(
        onto baseImage: CIImage,
        pixelBuffer: CVPixelBuffer?,
        settings: VideoFilterSettings,
        time: TimeInterval
    ) -> CIImage {
        let needsFace = settings.rosyBlush > 0.01 || settings.cuteAccessory != .none
        let needsFrame = settings.cuteFrame != .none
        guard needsFace || needsFrame else { return baseImage }

        if needsFace, let pixelBuffer {
            updateFaceTracking(pixelBuffer: pixelBuffer, now: time)
        }

        let extent = baseImage.extent
        guard extent.width > 1, extent.height > 1 else { return baseImage }

        // Render overlays at a crisp capped resolution for silky 60fps performance
        let maxDim: CGFloat = 1280
        let scale = min(1.0, maxDim / max(extent.width, extent.height))
        let drawSize = CGSize(
            width: max(64, round(extent.width * scale)),
            height: max(64, round(extent.height * scale))
        )

        let activeFace: SmoothedFacePose?
        if let face = smoothedFace, (time - face.lastSeenTime) < 0.55 {
            activeFace = face
        } else if needsFace && pixelBuffer == nil {
            // Centered fallback pose when testing on a virtual placeholder tile
            activeFace = SmoothedFacePose(
                boundingBox: CGRect(x: 0.34, y: 0.30, width: 0.32, height: 0.42),
                leftEyeCenter: CGPoint(x: 0.44, y: 0.56),
                rightEyeCenter: CGPoint(x: 0.56, y: 0.56),
                rollRadians: 0,
                lastSeenTime: time
            )
        } else {
            activeFace = nil
        }

        let overlayCI = renderCGOverlay(size: drawSize) { ctx in
            if let face = activeFace {
                if settings.rosyBlush > 0.01 {
                    drawRosyBlush(ctx: ctx, face: face, size: drawSize, intensity: CGFloat(settings.rosyBlush))
                }
                if settings.cuteAccessory != .none {
                    drawAccessory(ctx: ctx, kind: settings.cuteAccessory, face: face, size: drawSize, time: time)
                }
            }

            if settings.cuteFrame != .none {
                drawCuteFrame(ctx: ctx, frame: settings.cuteFrame, size: drawSize, time: time)
            }
        }

        let positioned: CIImage
        if scale < 0.999 {
            let sx = extent.width / drawSize.width
            let sy = extent.height / drawSize.height
            positioned = overlayCI
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
        } else {
            positioned = overlayCI.transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
        }

        return positioned.composited(over: baseImage).cropped(to: extent)
    }

    // MARK: - Vision Face Tracking (Smoothed)

    private func updateFaceTracking(pixelBuffer: CVPixelBuffer, now: TimeInterval) {
        frameCounter += 1
        // Run Vision landmark detection every 2nd frame for ultra-low CPU/GPU overhead
        if frameCounter % 2 != 1 && smoothedFace != nil {
            return
        }

        do {
            try sequenceHandler.perform([faceRequest], on: pixelBuffer)
            guard let observation = faceRequest.results?.max(by: {
                ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height)
            }) else {
                return
            }

            let box = observation.boundingBox
            let roll = CGFloat(observation.roll?.doubleValue ?? 0)
            let leftEye = landmarkCenter(observation.landmarks?.leftEye, in: box)
            let rightEye = landmarkCenter(observation.landmarks?.rightEye, in: box)

            if let prev = smoothedFace, (now - prev.lastSeenTime) < 0.5 {
                let a: CGFloat = 0.38
                smoothedFace = SmoothedFacePose(
                    boundingBox: lerpRect(prev.boundingBox, box, a),
                    leftEyeCenter: lerpPoint(prev.leftEyeCenter, leftEye, a),
                    rightEyeCenter: lerpPoint(prev.rightEyeCenter, rightEye, a),
                    rollRadians: prev.rollRadians + (roll - prev.rollRadians) * a,
                    lastSeenTime: now
                )
            } else {
                smoothedFace = SmoothedFacePose(
                    boundingBox: box,
                    leftEyeCenter: leftEye,
                    rightEyeCenter: rightEye,
                    rollRadians: roll,
                    lastSeenTime: now
                )
            }
        } catch {
            // Ignore transient Vision tracking frame errors
        }
    }

    private func landmarkCenter(_ region: VNFaceLandmarkRegion2D?, in box: CGRect) -> CGPoint? {
        guard let pts = region?.normalizedPoints, !pts.isEmpty else { return nil }
        let avgX = pts.reduce(0.0) { $0 + $1.x } / CGFloat(pts.count)
        let avgY = pts.reduce(0.0) { $0 + $1.y } / CGFloat(pts.count)
        return CGPoint(x: box.minX + avgX * box.width, y: box.minY + avgY * box.height)
    }

    // MARK: - Rosy Kawaii Blush

    private func drawRosyBlush(ctx: CGContext, face: SmoothedFacePose, size: CGSize, intensity: CGFloat) {
        let faceRect = denormalize(face.boundingBox, in: size)
        let leftCheek: CGPoint
        let rightCheek: CGPoint

        if let le = face.leftEyeCenter, let re = face.rightEyeCenter {
            let lePx = CGPoint(x: le.x * size.width, y: le.y * size.height)
            let rePx = CGPoint(x: re.x * size.width, y: re.y * size.height)
            let drop = faceRect.height * 0.22
            leftCheek = CGPoint(x: lePx.x - faceRect.width * 0.05, y: lePx.y - drop)
            rightCheek = CGPoint(x: rePx.x + faceRect.width * 0.05, y: rePx.y - drop)
        } else {
            leftCheek = CGPoint(x: faceRect.minX + faceRect.width * 0.24, y: faceRect.minY + faceRect.height * 0.42)
            rightCheek = CGPoint(x: faceRect.minX + faceRect.width * 0.76, y: faceRect.minY + faceRect.height * 0.42)
        }

        let radius = faceRect.width * 0.19
        let alpha = min(0.52, intensity * 0.48)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let colors = [
            NSColor(calibratedRed: 1.0, green: 0.44, blue: 0.62, alpha: alpha).cgColor,
            NSColor(calibratedRed: 1.0, green: 0.58, blue: 0.68, alpha: alpha * 0.35).cgColor,
            NSColor(calibratedRed: 1.0, green: 0.58, blue: 0.68, alpha: 0.0).cgColor
        ] as CFArray

        guard let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 0.55, 1.0]) else { return }

        for cheek in [leftCheek, rightCheek] {
            ctx.saveGState()
            ctx.translateBy(x: cheek.x, y: cheek.y)
            ctx.scaleBy(x: 1.22, y: 0.85)
            ctx.drawRadialGradient(grad, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: [])
            ctx.restoreGState()
        }
    }

    // MARK: - Face-Tracked Cute AR Accessories

    private func drawAccessory(ctx: CGContext, kind: CuteAccessoryKind, face: SmoothedFacePose, size: CGSize, time: TimeInterval) {
        let faceRect = denormalize(face.boundingBox, in: size)
        let headTopCenter = CGPoint(x: faceRect.midX, y: faceRect.maxY)
        let fw = faceRect.width
        let fh = faceRect.height

        ctx.saveGState()
        ctx.translateBy(x: faceRect.midX, y: faceRect.midY)
        ctx.rotate(by: face.rollRadians * 0.65)
        ctx.translateBy(x: -faceRect.midX, y: -faceRect.midY)

        switch kind {
        case .none:
            break

        case .catEars:
            let earW = fw * 0.36
            let earH = fh * 0.38
            let bob = CGFloat(sin(time * 3.0)) * 3.0

            // Left & Right curved cat ears
            drawCatEar(ctx: ctx, base: CGPoint(x: headTopCenter.x - fw * 0.34, y: headTopCenter.y - fh * 0.04 + bob), width: earW, height: earH, tilt: 0.24)
            drawCatEar(ctx: ctx, base: CGPoint(x: headTopCenter.x + fw * 0.34, y: headTopCenter.y - fh * 0.04 + bob), width: earW, height: earH, tilt: -0.24)

            // Cute delicate pastel whiskers on cheeks
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(max(2.0, fw * 0.012))
            ctx.setLineCap(.round)
            let wY = faceRect.minY + fh * 0.36
            for i in -1...1 {
                let dy = CGFloat(i) * fh * 0.055
                ctx.move(to: CGPoint(x: faceRect.minX + fw * 0.14, y: wY + dy))
                ctx.addLine(to: CGPoint(x: faceRect.minX - fw * 0.10, y: wY + dy * 1.4))
                ctx.move(to: CGPoint(x: faceRect.maxX - fw * 0.14, y: wY + dy))
                ctx.addLine(to: CGPoint(x: faceRect.maxX + fw * 0.10, y: wY + dy * 1.4))
            }
            ctx.strokePath()

        case .bunnyEars:
            let earW = fw * 0.24
            let earH = fh * 0.68
            let sway = CGFloat(sin(time * 2.8)) * 0.06
            drawBunnyEar(ctx: ctx, base: CGPoint(x: headTopCenter.x - fw * 0.23, y: headTopCenter.y - fh * 0.02), width: earW, height: earH, tilt: 0.18 + sway)
            drawBunnyEar(ctx: ctx, base: CGPoint(x: headTopCenter.x + fw * 0.23, y: headTopCenter.y - fh * 0.02), width: earW, height: earH, tilt: -0.18 + sway)

        case .sakuraCrown:
            let count = 5
            for i in 0..<count {
                let norm = CGFloat(i) / CGFloat(count - 1) - 0.5 // -0.5 ... 0.5
                let x = headTopCenter.x + norm * fw * 1.05
                let archY = headTopCenter.y + fh * 0.06 + (1.0 - abs(norm) * 1.6) * fh * 0.12
                let radius = fw * (i == 2 ? 0.14 : 0.115)
                let spin = CGFloat(sin(time * 1.6 + Double(i))) * 0.15
                drawSakuraFlower(ctx: ctx, center: CGPoint(x: x, y: archY), radius: radius, rotation: spin)
            }

        case .heartCrown:
            let palette: [NSColor] = [
                NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.68, alpha: 0.95),
                NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.52, alpha: 0.95),
                NSColor(calibratedRed: 0.98, green: 0.34, blue: 0.58, alpha: 0.98),
                NSColor(calibratedRed: 0.80, green: 0.56, blue: 1.0, alpha: 0.95),
                NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.72, alpha: 0.95)
            ]
            for i in 0..<5 {
                let norm = CGFloat(i) / 4.0 - 0.5
                let bob = CGFloat(sin(time * 3.0 + Double(i) * 1.1)) * 6.0
                let x = headTopCenter.x + norm * fw * 1.08
                let y = headTopCenter.y + fh * 0.16 + (1.0 - abs(norm) * 1.5) * fh * 0.12 + bob
                let s = fw * (i == 2 ? 0.16 : 0.125)
                drawHeart(ctx: ctx, center: CGPoint(x: x, y: y), size: s, color: palette[i])
            }

        case .angelHalo:
            let bob = CGFloat(sin(time * 2.5)) * 6.0
            let haloRect = CGRect(
                x: headTopCenter.x - fw * 0.42,
                y: headTopCenter.y + fh * 0.16 + bob,
                width: fw * 0.84,
                height: fh * 0.16
            )
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 18, color: NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.42, alpha: 0.95).cgColor)
            ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.94, blue: 0.68, alpha: 0.96).cgColor)
            ctx.setLineWidth(max(5, fw * 0.032))
            ctx.strokeEllipse(in: haloRect)
            ctx.restoreGState()

            drawSparkleStar(ctx: ctx, center: CGPoint(x: haloRect.minX - 6, y: haloRect.midY + 6), radius: fw * 0.08, color: .white.withAlphaComponent(0.92))
            drawSparkleStar(ctx: ctx, center: CGPoint(x: haloRect.maxX + 8, y: haloRect.midY + 10), radius: fw * 0.065, color: NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.55, alpha: 0.95))

        case .starGlasses:
            let le = face.leftEyeCenter.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                ?? CGPoint(x: faceRect.minX + fw * 0.30, y: faceRect.minY + fh * 0.60)
            let re = face.rightEyeCenter.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                ?? CGPoint(x: faceRect.minX + fw * 0.70, y: faceRect.minY + fh * 0.60)
            let eyeDist = hypot(re.x - le.x, re.y - le.y)
            let r = max(fw * 0.19, eyeDist * 0.46)

            // Bridge
            ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.34, alpha: 0.95).cgColor)
            ctx.setLineWidth(max(3, r * 0.12))
            ctx.move(to: CGPoint(x: le.x + r * 0.6, y: le.y + r * 0.1))
            ctx.addLine(to: CGPoint(x: re.x - r * 0.6, y: re.y + r * 0.1))
            ctx.strokePath()

            drawFivePointStarLens(ctx: ctx, center: le, outerRadius: r)
            drawFivePointStarLens(ctx: ctx, center: re, outerRadius: r)

        case .fairySparkles:
            for i in 0..<10 {
                let angle = Double(i) * (.pi * 2.0 / 10.0) + time * 0.75
                let rx = fw * 0.76
                let ry = fh * 0.70
                let cx = faceRect.midX + CGFloat(cos(angle)) * rx
                let cy = faceRect.midY + fh * 0.08 + CGFloat(sin(angle)) * ry
                let twinkle = CGFloat(0.45 + 0.55 * abs(sin(time * 3.4 + Double(i) * 1.3)))
                let r = fw * (i % 2 == 0 ? 0.085 : 0.06) * twinkle
                let col = i % 2 == 0
                    ? NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.90, alpha: twinkle)
                    : NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.68, alpha: twinkle)
                drawSparkleStar(ctx: ctx, center: CGPoint(x: cx, y: cy), radius: r, color: col)
            }
        }

        ctx.restoreGState()
    }

    // MARK: - Animated Cute Camera Frames

    private func drawCuteFrame(ctx: CGContext, frame: CuteCameraFrame, size: CGSize, time: TimeInterval) {
        switch frame {
        case .none:
            break

        case .sakuraPetals:
            for i in 0..<16 {
                let seed = Double(i) * 1.618033
                let speed = 0.08 + Double(i % 4) * 0.028
                let prog = (time * speed + seed).truncatingRemainder(dividingBy: 1.0)
                let x = size.width * CGFloat(((seed * 0.73).truncatingRemainder(dividingBy: 1.0) + sin(time * 1.4 + seed) * 0.05 + 1.0).truncatingRemainder(dividingBy: 1.0))
                let y = size.height * CGFloat(1.08 - prog * 1.18)
                let radius = min(size.width, size.height) * CGFloat(0.018 + Double(i % 3) * 0.007)
                drawSakuraFlower(ctx: ctx, center: CGPoint(x: x, y: y), radius: radius, rotation: CGFloat(time * 1.1 + seed))
            }

        case .twinkleStars:
            for i in 0..<18 {
                let seed = Double(i) * 2.31
                let onLeft = i % 2 == 0
                let edgeInset = CGFloat(0.04 + (abs(sin(seed * 3.1)) * 0.16))
                let x = onLeft ? size.width * edgeInset : size.width * (1.0 - edgeInset)
                let y = size.height * CGFloat(0.08 + abs(cos(seed * 1.9)) * 0.84)
                let pulse = CGFloat(0.35 + 0.65 * abs(sin(time * 2.6 + seed)))
                let r = min(size.width, size.height) * 0.024 * pulse
                let col = i % 3 == 0
                    ? NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.88, alpha: pulse)
                    : NSColor(calibratedRed: 1.0, green: 0.95, blue: 0.68, alpha: pulse)
                drawSparkleStar(ctx: ctx, center: CGPoint(x: x, y: y), radius: r, color: col)
            }

        case .floatingHearts:
            let colors: [NSColor] = [
                NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.72, alpha: 0.82),
                NSColor(calibratedRed: 1.0, green: 0.64, blue: 0.58, alpha: 0.82),
                NSColor(calibratedRed: 0.86, green: 0.58, blue: 1.0, alpha: 0.82)
            ]
            for i in 0..<12 {
                let seed = Double(i) * 1.93
                let prog = (time * (0.09 + Double(i % 3) * 0.025) + seed).truncatingRemainder(dividingBy: 1.0)
                let onLeft = i % 2 == 0
                let baseX = onLeft ? size.width * CGFloat(0.06 + Double(i % 4) * 0.03) : size.width * CGFloat(0.94 - Double(i % 4) * 0.03)
                let x = baseX + CGFloat(sin(time * 2.0 + seed) * 16.0)
                let y = size.height * CGFloat(prog * 1.08 - 0.04)
                let alpha = CGFloat(sin(prog * .pi))
                let s = min(size.width, size.height) * CGFloat(0.028 + Double(i % 3) * 0.008)
                drawHeart(ctx: ctx, center: CGPoint(x: x, y: y), size: s, color: colors[i % colors.count].withAlphaComponent(alpha * 0.88))
            }

        case .kawaiiRibbon:
            let inset = min(size.width, size.height) * 0.026
            let borderRect = CGRect(x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset * 2)
            let path = CGPath(roundedRect: borderRect, cornerWidth: 28, cornerHeight: 28, transform: nil)
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 14, color: NSColor(calibratedRed: 1.0, green: 0.56, blue: 0.78, alpha: 0.75).cgColor)
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.86, alpha: 0.90).cgColor)
            ctx.setLineWidth(5)
            ctx.strokePath()
            ctx.restoreGState()

            // Corner sparkles & sakura accents
            let r = min(size.width, size.height) * 0.030
            drawSakuraFlower(ctx: ctx, center: CGPoint(x: borderRect.minX + 18, y: borderRect.maxY - 18), radius: r, rotation: CGFloat(sin(time) * 0.2))
            drawSakuraFlower(ctx: ctx, center: CGPoint(x: borderRect.maxX - 18, y: borderRect.maxY - 18), radius: r, rotation: CGFloat(-sin(time) * 0.2))
            drawSparkleStar(ctx: ctx, center: CGPoint(x: borderRect.minX + 24, y: borderRect.minY + 24), radius: r * 0.8, color: .white.withAlphaComponent(0.92))
            drawSparkleStar(ctx: ctx, center: CGPoint(x: borderRect.maxX - 24, y: borderRect.minY + 24), radius: r * 0.8, color: .white.withAlphaComponent(0.92))
        }
    }

    // MARK: - Kawaii Vector Primitives

    private func drawCatEar(ctx: CGContext, base: CGPoint, width: CGFloat, height: CGFloat, tilt: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: base.x, y: base.y)
        ctx.rotate(by: tilt)

        let outer = CGMutablePath()
        outer.move(to: CGPoint(x: -width * 0.52, y: 0))
        outer.addQuadCurve(to: CGPoint(x: 0, y: height), control: CGPoint(x: -width * 0.36, y: height * 0.72))
        outer.addQuadCurve(to: CGPoint(x: width * 0.52, y: 0), control: CGPoint(x: width * 0.36, y: height * 0.72))
        outer.closeSubpath()

        ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.98, alpha: 0.96).cgColor)
        ctx.addPath(outer)
        ctx.fillPath()

        ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.68, blue: 0.82, alpha: 0.95).cgColor)
        ctx.setLineWidth(3)
        ctx.addPath(outer)
        ctx.strokePath()

        let inner = CGMutablePath()
        inner.move(to: CGPoint(x: -width * 0.30, y: height * 0.12))
        inner.addQuadCurve(to: CGPoint(x: 0, y: height * 0.76), control: CGPoint(x: -width * 0.20, y: height * 0.54))
        inner.addQuadCurve(to: CGPoint(x: width * 0.30, y: height * 0.12), control: CGPoint(x: width * 0.20, y: height * 0.54))
        inner.closeSubpath()

        ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.78, alpha: 0.88).cgColor)
        ctx.addPath(inner)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawBunnyEar(ctx: CGContext, base: CGPoint, width: CGFloat, height: CGFloat, tilt: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: base.x, y: base.y)
        ctx.rotate(by: tilt)

        let outerRect = CGRect(x: -width * 0.5, y: 0, width: width, height: height)
        ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.97, blue: 0.99, alpha: 0.96).cgColor)
        ctx.fillEllipse(in: outerRect)
        ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.86, alpha: 0.9).cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: outerRect)

        let innerRect = CGRect(x: -width * 0.28, y: height * 0.12, width: width * 0.56, height: height * 0.72)
        ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.66, blue: 0.82, alpha: 0.85).cgColor)
        ctx.fillEllipse(in: innerRect)
        ctx.restoreGState()
    }

    private func drawSakuraFlower(ctx: CGContext, center: CGPoint, radius: CGFloat, rotation: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: rotation)

        for i in 0..<5 {
            ctx.saveGState()
            ctx.rotate(by: CGFloat(i) * (.pi * 2.0 / 5.0))
            let petalRect = CGRect(x: -radius * 0.34, y: radius * 0.10, width: radius * 0.68, height: radius * 0.92)
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.86, alpha: 0.92).cgColor)
            ctx.fillEllipse(in: petalRect)
            ctx.restoreGState()
        }

        let coreR = radius * 0.24
        ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.42, alpha: 0.98).cgColor)
        ctx.fillEllipse(in: CGRect(x: -coreR, y: -coreR, width: coreR * 2, height: coreR * 2))
        ctx.restoreGState()
    }

    private func drawHeart(ctx: CGContext, center: CGPoint, size: CGFloat, color: NSColor) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        let s = size * 0.55
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -s * 0.9))
        path.addCurve(to: CGPoint(x: -s, y: s * 0.25), control1: CGPoint(x: -s * 0.9, y: -s * 0.35), control2: CGPoint(x: -s, y: -s * 0.05))
        path.addCurve(to: CGPoint(x: 0, y: s * 0.5), control1: CGPoint(x: -s, y: s * 0.95), control2: CGPoint(x: -s * 0.15, y: s * 0.95))
        path.addCurve(to: CGPoint(x: s, y: s * 0.25), control1: CGPoint(x: s * 0.15, y: s * 0.95), control2: CGPoint(x: s, y: s * 0.95))
        path.addCurve(to: CGPoint(x: 0, y: -s * 0.9), control1: CGPoint(x: s, y: -s * 0.05), control2: CGPoint(x: s * 0.9, y: -s * 0.35))
        path.closeSubpath()

        ctx.setFillColor(color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawSparkleStar(ctx: CGContext, center: CGPoint, radius: CGFloat, color: NSColor) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        let inner = radius * 0.22
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: radius))
        path.addQuadCurve(to: CGPoint(x: radius, y: 0), control: CGPoint(x: inner, y: inner))
        path.addQuadCurve(to: CGPoint(x: 0, y: -radius), control: CGPoint(x: inner, y: -inner))
        path.addQuadCurve(to: CGPoint(x: -radius, y: 0), control: CGPoint(x: -inner, y: -inner))
        path.addQuadCurve(to: CGPoint(x: 0, y: radius), control: CGPoint(x: -inner, y: inner))
        path.closeSubpath()

        ctx.setShadow(offset: .zero, blur: 8, color: color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawFivePointStarLens(ctx: CGContext, center: CGPoint, outerRadius: CGFloat) {
        let innerRadius = outerRadius * 0.48
        let path = CGMutablePath()
        for i in 0..<10 {
            let angle = CGFloat(i) * (.pi / 5.0) + (.pi / 2.0)
            let r = (i % 2 == 0) ? outerRadius : innerRadius
            let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()

        ctx.saveGState()
        ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.72, alpha: 0.48).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.85, blue: 0.38, alpha: 0.95).cgColor)
        ctx.setLineWidth(max(3, outerRadius * 0.11))
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: - Helpers

    private func denormalize(_ box: CGRect, in size: CGSize) -> CGRect {
        CGRect(
            x: box.minX * size.width,
            y: box.minY * size.height,
            width: box.width * size.width,
            height: box.height * size.height
        )
    }

    private func lerpRect(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(
            x: a.origin.x + (b.origin.x - a.origin.x) * t,
            y: a.origin.y + (b.origin.y - a.origin.y) * t,
            width: a.size.width + (b.size.width - a.size.width) * t,
            height: a.size.height + (b.size.height - a.size.height) * t
        )
    }

    private func lerpPoint(_ a: CGPoint?, _ b: CGPoint?, _ t: CGFloat) -> CGPoint? {
        guard let b else { return a }
        guard let a else { return b }
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    private func renderCGOverlay(size: CGSize, draw: (CGContext) -> Void) -> CIImage {
        let w = max(1, Int(size.width))
        let h = max(1, Int(size.height))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return CIImage.empty()
        }
        draw(ctx)
        guard let cg = ctx.makeImage() else { return CIImage.empty() }
        return CIImage(cgImage: cg)
    }
}
