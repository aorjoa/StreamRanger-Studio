import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation
import StreamRangerCore
import Vision

public struct ActiveReactionBurst: Sendable {
    public let id: UUID
    public let kind: ReactionEffectKind
    public let startedAt: TimeInterval
    public let duration: TimeInterval

    public init(id: UUID = UUID(), kind: ReactionEffectKind, startedAt: TimeInterval, duration: TimeInterval = 2.6) {
        self.id = id
        self.kind = kind
        self.startedAt = startedAt
        self.duration = duration
    }
}

/// GPU-accelerated per-participant CoreImage filter + Vision person segmentation + Kawaii AR pipeline.
public final class VideoFilterPipeline: @unchecked Sendable {
    private let segmentationRequest: VNGeneratePersonSegmentationRequest
    private let sequenceHandler = VNSequenceRequestHandler()
    private let cuteARRenderer = CuteARRenderer()
    private var cachedBackgroundImages: [String: CIImage] = [:]

    public init() {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .fast
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        self.segmentationRequest = req
    }

    public func process(
        pixelBuffer: CVPixelBuffer,
        filterSettings: VideoFilterSettings,
        virtualBackground: VirtualBackgroundMode,
        time: TimeInterval = 0
    ) -> CIImage {
        var image = CIImage(cvPixelBuffer: pixelBuffer)

        if case .none = virtualBackground {
            // Skip segmentation overhead when no virtual background is active
        } else {
            image = applyVirtualBackground(to: image, pixelBuffer: pixelBuffer, mode: virtualBackground)
        }

        image = applyColorFilters(to: image, settings: filterSettings)
        image = cuteARRenderer.renderCuteOverlays(
            onto: image,
            pixelBuffer: pixelBuffer,
            settings: filterSettings,
            time: time
        )
        return image
    }

    public func applyCuteOverlaysToPlaceholder(
        _ image: CIImage,
        settings: VideoFilterSettings,
        time: TimeInterval
    ) -> CIImage {
        cuteARRenderer.renderCuteOverlays(onto: image, pixelBuffer: nil, settings: settings, time: time)
    }

    public func applyColorFilters(to input: CIImage, settings: VideoFilterSettings) -> CIImage {
        var image = input
        let extent = input.extent

        var brightness = settings.brightness
        var contrast = settings.contrast
        var saturation = settings.saturation
        var warmth = settings.warmth
        var tint: Double = 0.0
        var vignette = settings.vignetteIntensity
        var bloom = settings.beautySmoothness
        var shadowLift: Double = 0.0

        switch settings.preset {
        case .natural:
            break
        case .peachGlow:
            brightness += 0.06
            contrast *= 0.96
            saturation *= 1.12
            warmth += 0.16
            tint += 18.0
            shadowLift = 0.28
            bloom = max(bloom, 0.36)
        case .sakuraDream:
            brightness += 0.07
            contrast *= 0.93
            saturation *= 1.06
            warmth -= 0.04
            tint += 34.0
            shadowLift = 0.34
            bloom = max(bloom, 0.48)
        case .koreanMilk:
            brightness += 0.09
            contrast *= 0.94
            saturation *= 0.96
            warmth -= 0.06
            tint += 12.0
            shadowLift = 0.40
            bloom = max(bloom, 0.42)
        case .goldenHour:
            brightness += 0.04
            contrast *= 1.04
            saturation *= 1.16
            warmth += 0.34
            tint += 10.0
            shadowLift = 0.18
            bloom = max(bloom, 0.32)
            vignette = max(vignette, 0.18)
        case .warmStudio:
            warmth += 0.25
            contrast *= 1.06
            saturation *= 1.08
            vignette = max(vignette, 0.22)
        case .crispDaylight:
            brightness += 0.04
            contrast *= 1.12
            saturation *= 1.06
            warmth -= 0.12
        case .cinemaTealOrange:
            contrast *= 1.16
            saturation *= 1.15
            warmth += 0.18
            vignette = max(vignette, 0.42)
        case .neonVibe:
            contrast *= 1.18
            saturation *= 1.38
            bloom = max(bloom, 0.28)
            vignette = max(vignette, 0.35)
        case .softBeauty:
            brightness += 0.06
            contrast *= 0.95
            warmth += 0.10
            tint += 10.0
            shadowLift = 0.25
            bloom = max(bloom, 0.44)
        case .monochromeEditorial:
            saturation = 0.0
            contrast *= 1.25
            vignette = max(vignette, 0.35)
        }

        if shadowLift > 0.01 {
            let hs = CIFilter.highlightShadowAdjust()
            hs.inputImage = image
            hs.shadowAmount = Float(shadowLift)
            hs.highlightAmount = 0.94
            if let out = hs.outputImage {
                image = out
            }
        }

        let colorControls = CIFilter.colorControls()
        colorControls.inputImage = image
        colorControls.brightness = Float(brightness)
        colorControls.contrast = Float(contrast)
        colorControls.saturation = Float(max(0, saturation))
        if let out = colorControls.outputImage {
            image = out
        }

        if abs(warmth) > 0.01 || abs(tint) > 0.5 {
            let tempFilter = CIFilter.temperatureAndTint()
            tempFilter.inputImage = image
            tempFilter.neutral = CIVector(x: 6500 + CGFloat(warmth * 2200), y: CGFloat(-tint))
            tempFilter.targetNeutral = CIVector(x: 6500, y: 0)
            if let out = tempFilter.outputImage {
                image = out
            }
        }

        if bloom > 0.01 {
            // Silky skin-softening glow (blends a soft blur + luminous bloom while preserving crisp eye detail)
            let bloomFilter = CIFilter.bloom()
            bloomFilter.inputImage = image
            bloomFilter.radius = Float(7.0 + bloom * 15.0)
            bloomFilter.intensity = Float(min(0.62, bloom * 0.52))
            if let out = bloomFilter.outputImage {
                image = out.cropped(to: extent)
            }
        }

        if vignette > 0.01 {
            let vignetteFilter = CIFilter.vignette()
            vignetteFilter.inputImage = image
            vignetteFilter.intensity = Float(vignette * 1.4)
            vignetteFilter.radius = 1.6
            if let out = vignetteFilter.outputImage {
                image = out.cropped(to: extent)
            }
        }

        return image.cropped(to: extent)
    }

    private func applyVirtualBackground(
        to foreground: CIImage,
        pixelBuffer: CVPixelBuffer,
        mode: VirtualBackgroundMode
    ) -> CIImage {
        let extent = foreground.extent
        do {
            try sequenceHandler.perform([segmentationRequest], on: pixelBuffer)
            guard let maskBuffer = segmentationRequest.results?.first?.pixelBuffer else {
                return foreground
            }

            let rawMask = CIImage(cvPixelBuffer: maskBuffer)
            let scaleX = extent.width / max(1, rawMask.extent.width)
            let scaleY = extent.height / max(1, rawMask.extent.height)
            let scaledMask = rawMask
                .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 1.8)
                .cropped(to: extent)

            let background: CIImage
            switch mode {
            case .none:
                return foreground
            case .blur(let radius):
                background = foreground
                    .clampedToExtent()
                    .applyingGaussianBlur(sigma: max(4, radius))
                    .cropped(to: extent)
            case .solidColor(let hex):
                background = CIImage(color: CIColor.fromHex(hex)).cropped(to: extent)
            case .imageFile(let path, _):
                if let bg = loadBackgroundImage(path: path) {
                    background = bg.aspectFill(into: extent)
                } else {
                    background = CIImage(color: CIColor.fromHex("#1A2036")).cropped(to: extent)
                }
            }

            let blend = CIFilter.blendWithMask()
            blend.inputImage = foreground
            blend.backgroundImage = background
            blend.maskImage = scaledMask
            return blend.outputImage?.cropped(to: extent) ?? foreground
        } catch {
            return foreground
        }
    }

    private func loadBackgroundImage(path: String) -> CIImage? {
        if let cached = cachedBackgroundImages[path] {
            return cached
        }
        let url = URL(fileURLWithPath: path)
        guard let image = CIImage(contentsOf: url) else { return nil }
        cachedBackgroundImages[path] = image
        return image
    }
}

public extension CIColor {
    static func fromHex(_ hex: String, alpha: CGFloat = 1.0) -> CIColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: CGFloat
        if cleaned.count == 6 {
            r = CGFloat((int >> 16) & 0xFF) / 255.0
            g = CGFloat((int >> 8) & 0xFF) / 255.0
            b = CGFloat(int & 0xFF) / 255.0
        } else {
            r = 0.08; g = 0.10; b = 0.18
        }
        return CIColor(red: r, green: g, blue: b, alpha: alpha)
    }
}

public extension CIImage {
    func aspectFill(into targetRect: CGRect) -> CIImage {
        let srcW = max(1, extent.width)
        let srcH = max(1, extent.height)
        let scale = max(targetRect.width / srcW, targetRect.height / srcH)
        let scaledW = srcW * scale
        let scaledH = srcH * scale
        let dx = targetRect.minX + (targetRect.width - scaledW) * 0.5 - extent.minX * scale
        let dy = targetRect.minY + (targetRect.height - scaledH) * 0.5 - extent.minY * scale

        let transform = CGAffineTransform(translationX: dx, y: dy)
            .scaledBy(x: scale, y: scale)
        return transformed(by: transform).cropped(to: targetRect)
    }

    func aspectFit(into targetRect: CGRect) -> CIImage {
        let srcW = max(1, extent.width)
        let srcH = max(1, extent.height)
        let scale = min(targetRect.width / srcW, targetRect.height / srcH)
        let scaledW = srcW * scale
        let scaledH = srcH * scale
        let dx = targetRect.minX + (targetRect.width - scaledW) * 0.5 - extent.minX * scale
        let dy = targetRect.minY + (targetRect.height - scaledH) * 0.5 - extent.minY * scale

        let transform = CGAffineTransform(translationX: dx, y: dy)
            .scaledBy(x: scale, y: scale)
        return transformed(by: transform)
    }
}
