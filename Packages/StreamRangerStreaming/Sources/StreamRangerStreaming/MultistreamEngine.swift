import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import StreamRangerCore

/// Coordinates single-pass hardware encoding (VideoToolbox H.264 + AudioToolbox AAC)
/// with independent per-destination RTMP/RTMPS publishers supporting hot-start and hot-stop.
public actor MultistreamEngine {
    private let encoder: HardwareEncoder
    private var publishers: [UUID: RTMPPublisher] = [:]
    private var encoderConsumerIDs: [UUID: UUID] = [:]
    private var telemetryByID: [UUID: DestinationTelemetry] = [:]
    private var telemetryObserver: (@Sendable ([UUID: DestinationTelemetry]) -> Void)?

    private var isEncoderRunning = false
    private var configuredSize = CGSize(width: 1920, height: 1080)
    private var configuredFPS: Double = 30.0
    private var configuredBitrateKbps: Int = 6000
    private var configuredAudioSampleRate: Int = 48_000

    public init(encoder: HardwareEncoder = HardwareEncoder()) {
        self.encoder = encoder
    }

    public func setTelemetryObserver(_ observer: (@Sendable ([UUID: DestinationTelemetry]) -> Void)?) {
        telemetryObserver = observer
    }

    public func configureEncoding(
        size: CGSize,
        fps: Double = 30.0,
        videoBitrateKbps: Int = 6000,
        audioSampleRate: Int = 48_000
    ) {
        configuredSize = size
        configuredFPS = fps
        configuredBitrateKbps = videoBitrateKbps
        configuredAudioSampleRate = audioSampleRate > 0 ? audioSampleRate : 48_000
    }

    public func currentTelemetry() -> [UUID: DestinationTelemetry] {
        telemetryByID
    }

    public func activeDestinationCount() -> Int {
        telemetryByID.values.filter { $0.state == .live || $0.state == .connecting }.count
    }

    /// Starts streaming to a single destination independently without disrupting other live streams.
    public func startDestination(_ destination: StreamDestination, streamKey: String) async throws {
        let trimmedKey = streamKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if destination.platform != .customRTMP && trimmedKey.isEmpty {
            let errMsg = "Stream key is empty. Paste your \(destination.platform.displayName) stream key in the Live tab."
            handleTelemetryUpdate(DestinationTelemetry(destinationID: destination.id, state: .error, lastError: errMsg))
            throw NSError(domain: "StreamRanger.RTMP", code: -10, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }

        if !isEncoderRunning {
            try encoder.configure(
                width: Int(configuredSize.width),
                height: Int(configuredSize.height),
                fps: configuredFPS,
                videoBitrateKbps: configuredBitrateKbps,
                audioSampleRate: configuredAudioSampleRate
            )
            isEncoderRunning = true
        }

        let publisher = publishers[destination.id] ?? RTMPPublisher(destinationID: destination.id) { [weak self] tel in
            Task {
                await self?.handleTelemetryUpdate(tel)
            }
        }
        publishers[destination.id] = publisher

        do {
            try await publisher.start(rtmpURL: destination.rtmpURL, streamKey: trimmedKey)
            handleTelemetryUpdate(await publisher.currentTelemetry())
        } catch {
            handleTelemetryUpdate(await publisher.currentTelemetry())
            if encoderConsumerIDs.isEmpty && isEncoderRunning {
                encoder.stop()
                isEncoderRunning = false
            }
            throw error
        }

        if let existingToken = encoderConsumerIDs.removeValue(forKey: destination.id) {
            encoder.removeConsumer(existingToken)
        }

        let consumerID = encoder.addConsumer { packet in
            Task {
                await publisher.sendPacket(packet)
            }
        }
        encoderConsumerIDs[destination.id] = consumerID
        encoder.requestKeyframe()
    }

    /// Stops a single destination independently; keeps encoding running for all remaining live destinations.
    public func stopDestination(id: UUID) async {
        if let token = encoderConsumerIDs.removeValue(forKey: id) {
            encoder.removeConsumer(token)
        }
        if let publisher = publishers[id] {
            await publisher.stop()
            let finalTelemetry = await publisher.currentTelemetry()
            handleTelemetryUpdate(finalTelemetry)
        }
        if encoderConsumerIDs.isEmpty && isEncoderRunning {
            encoder.stop()
            isEncoderRunning = false
        }
    }

    public func startAllEnabled(
        destinations: [StreamDestination],
        secretStore: SecretStoreProtocol,
        streamKeyOverrides: [UUID: String] = [:]
    ) async -> [UUID: Error] {
        let enabled = destinations.filter(\.isEnabledForGoLive)
        var errors: [UUID: Error] = [:]

        await withTaskGroup(of: (UUID, Error?).self) { group in
            for dest in enabled {
                let draft = streamKeyOverrides[dest.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let stored = (try? secretStore.loadSecret(forKey: dest.streamKeyIdentifier))?.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = (draft?.isEmpty == false ? draft : stored) ?? ""

                group.addTask {
                    do {
                        try await self.startDestination(dest, streamKey: key)
                        return (dest.id, nil)
                    } catch {
                        return (dest.id, error)
                    }
                }
            }

            for await (id, error) in group {
                if let error {
                    errors[id] = error
                }
            }
        }
        return errors
    }

    public func stopAll() async {
        let ids = Array(publishers.keys)
        for id in ids {
            await stopDestination(id: id)
        }
        if isEncoderRunning {
            encoder.stop()
            isEncoderRunning = false
        }
    }

    public nonisolated func submitVideoFrame(_ pixelBuffer: CVPixelBuffer, pts: CMTime) {
        encoder.encodeVideo(pixelBuffer: pixelBuffer, pts: pts)
    }

    public nonisolated func submitAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        encoder.encodeAudio(buffer: buffer)
    }

    private func handleTelemetryUpdate(_ telemetry: DestinationTelemetry) {
        telemetryByID[telemetry.destinationID] = telemetry
        telemetryObserver?(telemetryByID)
    }
}
