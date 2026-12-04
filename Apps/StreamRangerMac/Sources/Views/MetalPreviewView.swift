import AppKit
import CoreImage
@preconcurrency import Metal
import MetalKit
import SwiftUI

/// Renders live `CIImage` frames directly into a Metal `MTKView` drawable with zero CPU readback.
public final class MetalPreviewCoordinator: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let ciContext: CIContext
    private let lock = NSLock()
    private var latestImage: CIImage?

    public init?(device: MTLDevice, ciContext: CIContext) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.commandQueue = queue
        self.ciContext = ciContext
        super.init()
    }

    public func updateImage(_ image: CIImage) {
        lock.withLock {
            latestImage = image
        }
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let drawableSize = view.drawableSize
        guard drawableSize.width > 0, drawableSize.height > 0 else { return }

        let image = lock.withLock { latestImage }
        let targetBounds = CGRect(origin: .zero, size: drawableSize)

        let toRender: CIImage
        if let image {
            let scale = min(drawableSize.width / max(1, image.extent.width), drawableSize.height / max(1, image.extent.height))
            let scaledW = image.extent.width * scale
            let scaledH = image.extent.height * scale
            let tx = (drawableSize.width - scaledW) * 0.5 - image.extent.minX * scale
            let ty = (drawableSize.height - scaledH) * 0.5 - image.extent.minY * scale
            let fitted = image.transformed(by: CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale))
            let bg = CIImage(color: CIColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1.0)).cropped(to: targetBounds)
            toRender = fitted.composited(over: bg).cropped(to: targetBounds)
        } else {
            toRender = CIImage(color: CIColor(red: 0.07, green: 0.09, blue: 0.15, alpha: 1.0)).cropped(to: targetBounds)
        }

        ciContext.render(
            toRender,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: targetBounds,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

struct MetalPreviewView: View {
    let coordinator: MetalPreviewCoordinator?
    let device: MTLDevice?
    var snapshotImage: NSImage? = nil

    var body: some View {
        if let snapshotImage {
            Image(nsImage: snapshotImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            LiveMTKViewRepresentable(coordinator: coordinator, device: device)
        }
    }
}

private struct LiveMTKViewRepresentable: NSViewRepresentable {
    let coordinator: MetalPreviewCoordinator?
    let device: MTLDevice?

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = device ?? MTLCreateSystemDefaultDevice()
        view.framebufferOnly = false
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 30
        view.clearColor = MTLClearColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1.0)
        view.delegate = coordinator
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        if nsView.delegate !== coordinator {
            nsView.delegate = coordinator
        }
    }
}
