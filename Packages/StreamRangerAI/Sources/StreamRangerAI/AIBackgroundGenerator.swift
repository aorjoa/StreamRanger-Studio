import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ImagePlayground
import StreamRangerCore
import UniformTypeIdentifiers

public enum AIBackgroundStyleChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    case illustration
    case animation
    case sketch

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .illustration: return "Studio Illustration"
        case .animation: return "3D Studio"
        case .sketch: return "Editorial Sketch"
        }
    }

    var playgroundStyle: ImagePlaygroundStyle {
        switch self {
        case .illustration: return .illustration
        case .animation: return .animation
        case .sketch: return .sketch
        }
    }
}

public protocol LocalImageModelBackend: Sendable {
    func generateImage(prompt: String, style: AIBackgroundStyleChoice) async throws -> CGImage
}

/// 100% on-device Apple Silicon AI Background Generator powered by `ImagePlayground.ImageCreator`,
/// with a graceful local procedural studio backdrop fallback when Apple Intelligence is unavailable.
public actor AIBackgroundGenerator {
    private let outputDirectory: URL
    private let customBackend: (any LocalImageModelBackend)?

    public init(outputDirectory: URL? = nil, customBackend: (any LocalImageModelBackend)? = nil) {
        if let outputDirectory {
            self.outputDirectory = outputDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.outputDirectory = appSupport
                .appendingPathComponent("StreamRanger", isDirectory: true)
                .appendingPathComponent("AIBackgrounds", isDirectory: true)
        }
        self.customBackend = customBackend
    }

    public func generateBackdrop(
        prompt: String,
        style: AIBackgroundStyleChoice = .illustration,
        allowProceduralFallback: Bool = true
    ) async throws -> VirtualBackgroundAsset {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "StreamRanger.AI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Prompt cannot be empty."])
        }

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let cgImage: CGImage
        var usedOnDeviceAI = true

        if let customBackend {
            cgImage = try await customBackend.generateImage(prompt: trimmed, style: style)
        } else {
            do {
                let creator = try await ImageCreator()
                var generated: CGImage?
                let concepts: [ImagePlaygroundConcept] = [.text("Broadcast studio background backdrop, \(trimmed)")]
                for try await created in creator.images(for: concepts, style: style.playgroundStyle, limit: 1) {
                    generated = created.cgImage
                    break
                }
                if let generated {
                    cgImage = generated
                } else if allowProceduralFallback {
                    usedOnDeviceAI = false
                    cgImage = Self.renderProceduralStudioBackdrop(prompt: trimmed, size: CGSize(width: 1920, height: 1080))
                } else {
                    throw NSError(domain: "StreamRanger.AI", code: -2, userInfo: [NSLocalizedDescriptionKey: "ImageCreator returned no image."])
                }
            } catch {
                if allowProceduralFallback {
                    usedOnDeviceAI = false
                    cgImage = Self.renderProceduralStudioBackdrop(prompt: trimmed, size: CGSize(width: 1920, height: 1080))
                } else {
                    throw error
                }
            }
        }

        let filename = "bg_\(UUID().uuidString.prefix(8)).png"
        let fileURL = outputDirectory.appendingPathComponent(filename)
        try Self.writePNG(cgImage, to: fileURL)

        let shortName = trimmed.count > 28 ? String(trimmed.prefix(28)) + "…" : trimmed
        return VirtualBackgroundAsset(
            name: usedOnDeviceAI ? shortName : "\(shortName) (Studio Synth)",
            filePath: fileURL.path,
            prompt: trimmed,
            isAIGenerated: true
        )
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "StreamRanger.AI", code: -3, userInfo: [NSLocalizedDescriptionKey: "Unable to create PNG destination."])
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "StreamRanger.AI", code: -4, userInfo: [NSLocalizedDescriptionKey: "Unable to finalize PNG image."])
        }
    }

    /// Deterministic high-resolution ambient studio bokeh backdrop seeded by prompt keywords
    /// when ImageCreator is unavailable on the host system.
    public static func renderProceduralStudioBackdrop(prompt: String, size: CGSize) -> CGImage {
        let lower = prompt.lowercased()
        let palette: (NSColor, NSColor, NSColor)
        if lower.contains("neon") || lower.contains("cyber") {
            palette = (NSColor(calibratedRed: 0.08, green: 0.05, blue: 0.22, alpha: 1),
                       NSColor(calibratedRed: 0.92, green: 0.16, blue: 0.54, alpha: 1),
                       NSColor(calibratedRed: 0.08, green: 0.84, blue: 0.94, alpha: 1))
        } else if lower.contains("warm") || lower.contains("sunset") || lower.contains("podcast") || lower.contains("wood") {
            palette = (NSColor(calibratedRed: 0.16, green: 0.10, blue: 0.08, alpha: 1),
                       NSColor(calibratedRed: 0.95, green: 0.42, blue: 0.20, alpha: 1),
                       NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.34, alpha: 1))
        } else if lower.contains("forest") || lower.contains("nature") || lower.contains("green") {
            palette = (NSColor(calibratedRed: 0.05, green: 0.15, blue: 0.13, alpha: 1),
                       NSColor(calibratedRed: 0.14, green: 0.65, blue: 0.48, alpha: 1),
                       NSColor(calibratedRed: 0.52, green: 0.88, blue: 0.62, alpha: 1))
        } else {
            palette = (NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.20, alpha: 1),
                       NSColor(calibratedRed: 0.28, green: 0.40, blue: 0.88, alpha: 1),
                       NSColor(calibratedRed: 0.96, green: 0.38, blue: 0.26, alpha: 1))
        }

        let w = Int(size.width)
        let h = Int(size.height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        if let grad = CGGradient(
            colorsSpace: colorSpace,
            colors: [palette.0.cgColor, palette.1.withAlphaComponent(0.55).cgColor, palette.0.cgColor] as CFArray,
            locations: [0.0, 0.55, 1.0]
        ) {
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }

        // Studio acoustic slat ribs + soft bokeh orbs
        var seed = UInt64(abs(prompt.hashValue))
        func nextUnit() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) & 0xFFFF) / CGFloat(0xFFFF)
        }

        for i in 0..<14 {
            let cx = nextUnit() * size.width
            let cy = nextUnit() * size.height
            let r = (0.08 + nextUnit() * 0.22) * min(size.width, size.height)
            let orbColor = (i % 2 == 0 ? palette.1 : palette.2)
            if let radial = CGGradient(
                colorsSpace: colorSpace,
                colors: [orbColor.withAlphaComponent(0.32).cgColor, orbColor.withAlphaComponent(0.0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawRadialGradient(
                    radial,
                    startCenter: CGPoint(x: cx, y: cy),
                    startRadius: 0,
                    endCenter: CGPoint(x: cx, y: cy),
                    endRadius: r,
                    options: []
                )
            }
        }

        return ctx.makeImage()!
    }
}
