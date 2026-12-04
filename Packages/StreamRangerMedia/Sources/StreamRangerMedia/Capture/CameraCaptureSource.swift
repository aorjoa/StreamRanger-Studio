@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

public struct CameraDeviceInfo: Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public final class CameraCaptureSource: NSObject, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let outputQueue = DispatchQueue(label: "com.streamranger.camera.output", qos: .userInteractive)
    private let stateLock = NSLock()
    private var frameHandler: (@Sendable (CVPixelBuffer, CMTime) -> Void)?
    private var isRunning = false

    public override init() {
        super.init()
    }

    public static func availableDevices() -> [CameraDeviceInfo] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices.map { CameraDeviceInfo(id: $0.uniqueID, name: $0.localizedName) }
    }

    public func start(
        deviceID: String? = nil,
        onFrame: @escaping @Sendable (CVPixelBuffer, CMTime) -> Void
    ) throws {
        stateLock.withLock {
            frameHandler = onFrame
        }

        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices

        let selectedDevice = deviceID.flatMap { id in devices.first(where: { $0.uniqueID == id }) }
            ?? AVCaptureDevice.default(for: .video)
            ?? devices.first

        guard let device = selectedDevice else {
            throw NSError(
                domain: "StreamRanger.Camera",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "No camera device available."]
            )
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        for input in session.inputs {
            session.removeInput(input)
        }
        for output in session.outputs {
            session.removeOutput(output)
        }

        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            throw NSError(
                domain: "StreamRanger.Camera",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Unable to attach camera input."]
            )
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: outputQueue)

        guard session.canAddOutput(output) else {
            throw NSError(
                domain: "StreamRanger.Camera",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "Unable to attach camera video output."]
            )
        }
        session.addOutput(output)

        stateLock.withLock { isRunning = true }
        DispatchQueue.global(qos: .userInitiated).async { [session] in
            session.startRunning()
        }
    }

    public func stop() {
        let shouldStop = stateLock.withLock { () -> Bool in
            let wasRunning = isRunning
            isRunning = false
            frameHandler = nil
            return wasRunning
        }
        if shouldStop || session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [session] in
                session.stopRunning()
            }
        }
    }
}

extension CameraCaptureSource: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let handler = stateLock.withLock { frameHandler }
        handler?(pixelBuffer, pts)
    }
}
