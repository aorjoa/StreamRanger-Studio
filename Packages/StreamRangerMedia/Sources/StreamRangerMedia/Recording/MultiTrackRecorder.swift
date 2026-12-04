@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import StreamRangerCore

public struct RecordedSessionManifest: Codable, Sendable, Identifiable {
    public let id: UUID
    public let sessionDirectoryPath: String
    public let masterVideoPath: String
    public let masterAudioPath: String?
    public let isolatedVideoPaths: [String: String]
    public let isolatedAudioPaths: [String: String]
    public let orientation: CanvasOrientation
    public let resolution: ResolutionTier
    public let codec: RecordingVideoCodec
    public let startedAt: Date
    public let endedAt: Date
    public let durationSeconds: Double

    public init(
        id: UUID = UUID(),
        sessionDirectoryPath: String,
        masterVideoPath: String,
        masterAudioPath: String?,
        isolatedVideoPaths: [String: String],
        isolatedAudioPaths: [String: String],
        orientation: CanvasOrientation,
        resolution: ResolutionTier,
        codec: RecordingVideoCodec,
        startedAt: Date,
        endedAt: Date,
        durationSeconds: Double
    ) {
        self.id = id
        self.sessionDirectoryPath = sessionDirectoryPath
        self.masterVideoPath = masterVideoPath
        self.masterAudioPath = masterAudioPath
        self.isolatedVideoPaths = isolatedVideoPaths
        self.isolatedAudioPaths = isolatedAudioPaths
        self.orientation = orientation
        self.resolution = resolution
        self.codec = codec
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = durationSeconds
    }
}

private final class IsolatedVideoTrackWriter {
    let name: String
    let fileURL: URL
    let assetWriter: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let audioInput: AVAssetWriterInput?
    let audioSampleRate: Double
    private var audioConverter: AVAudioConverter?
    private var converterSourceFormat: AVAudioFormat?
    private var writtenAudioSamples: Int64 = 0
    var hasStarted = false

    init(
        name: String,
        fileURL: URL,
        size: CGSize,
        codec: RecordingVideoCodec,
        includeAudio: Bool = false,
        audioSampleRate: Double = 48_000
    ) throws {
        self.name = name
        self.fileURL = fileURL
        self.audioSampleRate = audioSampleRate > 0 ? audioSampleRate : 48_000
        self.assetWriter = try AVAssetWriter(outputURL: fileURL, fileType: .mov)

        let codecType: AVVideoCodecType
        switch codec {
        case .hevc: codecType = .hevc
        case .h264: codecType = .h264
        case .proRes422: codecType = .proRes422
        }

        var settings: [String: Any] = [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ]

        if codec != .proRes422 {
            let is4K = max(size.width, size.height) >= 3840
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: is4K ? 28_000_000 : 10_000_000,
                AVVideoMaxKeyFrameIntervalKey: 60
            ]
        }

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height)
        ]

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        guard assetWriter.canAdd(input) else {
            throw NSError(domain: "StreamRanger.Recorder", code: -10, userInfo: [NSLocalizedDescriptionKey: "Cannot add video writer input for \(name)"])
        }
        assetWriter.add(input)

        var createdAudioInput: AVAssetWriterInput?
        if includeAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: self.audioSampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = true
            if assetWriter.canAdd(aInput) {
                assetWriter.add(aInput)
                createdAudioInput = aInput
            }
        }

        self.input = input
        self.adaptor = adaptor
        self.audioInput = createdAudioInput
    }

    func append(_ buffer: CVPixelBuffer, pts: CMTime) {
        if !hasStarted {
            guard assetWriter.startWriting() else { return }
            assetWriter.startSession(atSourceTime: pts)
            hasStarted = true
        }
        guard assetWriter.status == .writing, input.isReadyForMoreMediaData else { return }
        adaptor.append(buffer, withPresentationTime: pts)
    }

    func appendAudio(_ pcmBuffer: AVAudioPCMBuffer) {
        guard hasStarted,
              let audioInput,
              assetWriter.status == .writing,
              audioInput.isReadyForMoreMediaData,
              pcmBuffer.frameLength > 0 else {
            return
        }

        let targetPCM: AVAudioPCMBuffer
        if abs(pcmBuffer.format.sampleRate - audioSampleRate) < 1.0 && pcmBuffer.format.channelCount == 2 {
            targetPCM = pcmBuffer
        } else {
            guard let targetFormat = AVAudioFormat(standardFormatWithSampleRate: audioSampleRate, channels: 2) else {
                return
            }
            if converterSourceFormat != pcmBuffer.format || audioConverter == nil {
                audioConverter = AVAudioConverter(from: pcmBuffer.format, to: targetFormat)
                converterSourceFormat = pcmBuffer.format
            }
            guard let converter = audioConverter else { return }
            let ratio = audioSampleRate / max(1, pcmBuffer.format.sampleRate)
            let outCapacity = AVAudioFrameCount(ceil(Double(pcmBuffer.frameLength) * ratio)) + 32
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
                return
            }
            var consumed = false
            var convErr: NSError?
            converter.convert(to: converted, error: &convErr) { _, outStatus in
                if consumed {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return pcmBuffer
            }
            guard convErr == nil, converted.frameLength > 0 else { return }
            targetPCM = converted
        }

        let pts = CMTime(value: writtenAudioSamples, timescale: Int32(audioSampleRate))
        guard let sampleBuffer = Self.makeInt16StereoSampleBuffer(from: targetPCM, sampleRate: audioSampleRate, pts: pts) else {
            return
        }
        if audioInput.append(sampleBuffer) {
            writtenAudioSamples += Int64(targetPCM.frameLength)
        }
    }

    func finish() async {
        guard hasStarted else { return }
        input.markAsFinished()
        audioInput?.markAsFinished()
        await withCheckedContinuation { continuation in
            assetWriter.finishWriting {
                continuation.resume()
            }
        }
    }

    private static func makeInt16StereoSampleBuffer(
        from pcmBuffer: AVAudioPCMBuffer,
        sampleRate: Double,
        pts: CMTime
    ) -> CMSampleBuffer? {
        let frameCount = Int(pcmBuffer.frameLength)
        guard frameCount > 0, let channelData = pcmBuffer.floatChannelData else { return nil }

        let chCount = Int(pcmBuffer.format.channelCount)
        let left = channelData[0]
        let right = chCount >= 2 ? channelData[1] : channelData[0]

        var interleaved = [Int16](repeating: 0, count: frameCount * 2)
        for i in 0..<frameCount {
            let l = max(-1.0, min(1.0, left[i]))
            let r = max(-1.0, min(1.0, right[i]))
            interleaved[i * 2] = Int16(l * Float(Int16.max))
            interleaved[i * 2 + 1] = Int16(r * Float(Int16.max))
        }

        let byteCount = interleaved.count * MemoryLayout<Int16>.size
        var blockBuffer: CMBlockBuffer?
        let allocStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard allocStatus == kCMBlockBufferNoErr, let blockBuffer else { return nil }

        let copyStatus = interleaved.withUnsafeBytes { rawBuf in
            CMBlockBufferReplaceDataBytes(
                with: rawBuf.baseAddress!,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        let fmtStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc else { return nil }

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr else { return nil }
        return sampleBuffer
    }
}

/// Records Program Master (up to 4K UHD HEVC/H.264/ProRes) plus separate per-participant
/// video tracks and uncompressed 48kHz 24-bit LPCM WAV audio stems, with gapless
/// Pause/Resume PTS compensation and one-click Restart for offline record-only sessions.
public final class MultiTrackRecorder: @unchecked Sendable {
    private let writerQueue = DispatchQueue(label: "com.streamranger.recorder.writer", qos: .userInitiated)
    private let lock = NSLock()

    private var state: RecordingLifecycleState = .idle
    private var config = RecordingConfig()
    private var orientation: CanvasOrientation = .landscape
    private var sessionDir: URL?
    private var startedAt = Date()

    private var masterWriter: IsolatedVideoTrackWriter?
    private var isolatedVideoWriters: [UUID: IsolatedVideoTrackWriter] = [:]
    private var participantLabels: [UUID: String] = [:]
    private var audioStemFiles: [String: AVAudioFile] = [:]

    private var firstRawPTS: CMTime?
    private var lastSubmittedPTS: CMTime = .zero
    private var isPausedOnQueue = false
    private var pauseBeganAtPTS: CMTime?
    private var accumulatedPauseOffset: CMTime = .zero
    private var lastAdjustedPTS: CMTime = .zero

    public init() {}

    public var currentState: RecordingLifecycleState {
        lock.withLock { state }
    }

    public var elapsedRecordingSeconds: Double {
        lock.withLock {
            guard state == .recording || state == .paused else { return 0 }
            return max(0, lastAdjustedPTS.seconds)
        }
    }

    public func start(
        config: RecordingConfig,
        orientation: CanvasOrientation,
        participants: [Participant],
        audioSampleRate: Double = 48_000
    ) throws -> URL {
        let baseDir: URL
        if config.outputDirectoryPath.isEmpty {
            let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            baseDir = movies.appendingPathComponent("StreamRanger Recordings", isDirectory: true)
        } else {
            baseDir = URL(fileURLWithPath: config.outputDirectoryPath, isDirectory: true)
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let folderName = "Session_\(formatter.string(from: Date()))_\(UUID().uuidString.prefix(4))"
        let newSessionDir = baseDir.appendingPathComponent(folderName, isDirectory: true)
        let tracksDir = newSessionDir.appendingPathComponent("Tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: tracksDir, withIntermediateDirectories: true)

        let canvasSize = orientation.pixelSize(for: config.resolution)
        let masterURL = newSessionDir.appendingPathComponent("Program_Master.mov")
        let master = try IsolatedVideoTrackWriter(
            name: "Program_Master",
            fileURL: masterURL,
            size: canvasSize,
            codec: config.codec,
            includeAudio: true,
            audioSampleRate: audioSampleRate
        )

        let labels = Dictionary(uniqueKeysWithValues: participants.map { ($0.id, Self.sanitizeFilename($0.displayName)) })

        writerQueue.sync {
            self.config = config
            self.orientation = orientation
            self.sessionDir = newSessionDir
            self.startedAt = Date()
            self.masterWriter = master
            self.isolatedVideoWriters = [:]
            self.participantLabels = labels
            self.audioStemFiles = [:]
            self.firstRawPTS = nil
            self.lastSubmittedPTS = .zero
            self.isPausedOnQueue = false
            self.pauseBeganAtPTS = nil
            self.accumulatedPauseOffset = .zero
            self.lastAdjustedPTS = .zero
        }

        lock.withLock {
            state = .recording
        }
        return newSessionDir
    }

    public func pause() {
        lock.withLock {
            guard state == .recording else { return }
            state = .paused
        }
        writerQueue.async {
            guard !self.isPausedOnQueue else { return }
            self.isPausedOnQueue = true
            if self.firstRawPTS != nil {
                self.pauseBeganAtPTS = self.lastSubmittedPTS
            }
        }
    }

    public func resume() {
        lock.withLock {
            guard state == .paused else { return }
            state = .recording
        }
        writerQueue.async {
            self.isPausedOnQueue = false
        }
    }

    public func restart(
        config: RecordingConfig,
        orientation: CanvasOrientation,
        participants: [Participant],
        audioSampleRate: Double = 48_000,
        discardPrevious: Bool = false
    ) async throws -> URL {
        let previousManifest = await stop()
        if discardPrevious, let dir = previousManifest?.sessionDirectoryPath {
            try? FileManager.default.removeItem(atPath: dir)
        }
        return try start(
            config: config,
            orientation: orientation,
            participants: participants,
            audioSampleRate: audioSampleRate
        )
    }

    public func appendProgramVideo(_ pixelBuffer: CVPixelBuffer, pts: CMTime) {
        let current = lock.withLock { state }
        guard current == .recording || current == .paused else { return }

        writerQueue.async {
            if self.firstRawPTS == nil {
                self.firstRawPTS = pts
            }
            self.lastSubmittedPTS = pts

            guard !self.isPausedOnQueue else {
                if self.pauseBeganAtPTS == nil {
                    self.pauseBeganAtPTS = pts
                }
                return
            }

            if let pausedAt = self.pauseBeganAtPTS {
                let pausedDelta = CMTimeSubtract(pts, pausedAt)
                if pausedDelta.seconds > 0 {
                    self.accumulatedPauseOffset = CMTimeAdd(self.accumulatedPauseOffset, pausedDelta)
                }
                self.pauseBeganAtPTS = nil
            }

            guard let startOrigin = self.firstRawPTS else { return }
            var adjusted = CMTimeSubtract(CMTimeSubtract(pts, startOrigin), self.accumulatedPauseOffset)
            if adjusted <= self.lastAdjustedPTS && self.masterWriter?.hasStarted == true {
                adjusted = CMTimeAdd(self.lastAdjustedPTS, CMTime(value: 1, timescale: 90_000))
            }
            guard adjusted.seconds >= 0 else { return }

            self.masterWriter?.append(pixelBuffer, pts: adjusted)
            self.lock.withLock {
                self.lastAdjustedPTS = adjusted
            }
        }
    }

    public func appendIsolatedVideo(participantID: UUID, pixelBuffer: CVPixelBuffer, pts: CMTime) {
        let activeState = lock.withLock { state }
        guard activeState == .recording || activeState == .paused else { return }

        writerQueue.async {
            guard !self.isPausedOnQueue else { return }
            guard self.config.recordSeparateVideoTracks, let dir = self.sessionDir else { return }
            guard let startOrigin = self.firstRawPTS else { return }
            let adjusted = CMTimeSubtract(CMTimeSubtract(pts, startOrigin), self.accumulatedPauseOffset)
            guard adjusted.seconds >= 0 else { return }

            let writer: IsolatedVideoTrackWriter
            if let existing = self.isolatedVideoWriters[participantID] {
                writer = existing
            } else {
                let width = CVPixelBufferGetWidth(pixelBuffer)
                let height = CVPixelBufferGetHeight(pixelBuffer)
                let label = self.participantLabels[participantID] ?? participantID.uuidString.prefix(8).description
                let url = dir
                    .appendingPathComponent("Tracks", isDirectory: true)
                    .appendingPathComponent("Video_\(label).mov")
                guard let created = try? IsolatedVideoTrackWriter(
                    name: label,
                    fileURL: url,
                    size: CGSize(width: width, height: height),
                    codec: self.config.codec
                ) else {
                    return
                }
                self.isolatedVideoWriters[participantID] = created
                writer = created
            }

            writer.append(pixelBuffer, pts: adjusted)
        }
    }

    public func appendAudioStem(name: String, buffer: AVAudioPCMBuffer) {
        let activeState = lock.withLock { state }
        guard activeState == .recording else { return }

        // Copy buffer safely before crossing queue boundary
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
            return
        }
        copy.frameLength = buffer.frameLength
        if let src = buffer.floatChannelData, let dst = copy.floatChannelData {
            let channels = Int(buffer.format.channelCount)
            let bytes = Int(buffer.frameLength) * MemoryLayout<Float>.size
            for ch in 0..<channels {
                memcpy(dst[ch], src[ch], bytes)
            }
        }

        writerQueue.async {
            guard !self.isPausedOnQueue else { return }

            // Always mux the Master bus audio track directly into Program_Master.mov
            if name == "Master" {
                self.masterWriter?.appendAudio(copy)
            }

            guard self.config.recordUncompressedAudioStems, let dir = self.sessionDir else { return }
            let sanitized = Self.sanitizeFilename(name)

            let audioFile: AVAudioFile
            if let existing = self.audioStemFiles[sanitized] {
                audioFile = existing
            } else {
                let url = dir
                    .appendingPathComponent("Tracks", isDirectory: true)
                    .appendingPathComponent("Audio_\(sanitized).wav")
                let wavSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: copy.format.sampleRate,
                    AVNumberOfChannelsKey: copy.format.channelCount,
                    AVLinearPCMBitDepthKey: 24,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false
                ]
                guard let created = try? AVAudioFile(
                    forWriting: url,
                    settings: wavSettings,
                    commonFormat: .pcmFormatFloat32,
                    interleaved: false
                ) else {
                    return
                }
                self.audioStemFiles[sanitized] = created
                audioFile = created
            }

            try? audioFile.write(from: copy)
        }
    }

    public func stop() async -> RecordedSessionManifest? {
        let canStop = lock.withLock { () -> Bool in
            guard state == .recording || state == .paused else { return false }
            state = .finalizing
            return true
        }
        guard canStop else { return nil }

        // Drain writerQueue and capture writers
        let captured = await withCheckedContinuation { (continuation: CheckedContinuation<(
            URL?,
            IsolatedVideoTrackWriter?,
            [UUID: IsolatedVideoTrackWriter],
            [String: AVAudioFile],
            CanvasOrientation,
            RecordingConfig,
            Date,
            Double
        ), Never>) in
            writerQueue.async {
                let result = (
                    self.sessionDir,
                    self.masterWriter,
                    self.isolatedVideoWriters,
                    self.audioStemFiles,
                    self.orientation,
                    self.config,
                    self.startedAt,
                    self.lock.withLock { self.lastAdjustedPTS.seconds }
                )
                self.masterWriter = nil
                self.isolatedVideoWriters = [:]
                self.audioStemFiles = [:]
                self.sessionDir = nil
                continuation.resume(returning: result)
            }
        }

        let (dir, master, isoVideos, audioStems, capturedOrientation, capturedConfig, startDate, durationSec) = captured
        await master?.finish()
        for writer in isoVideos.values {
            await writer.finish()
        }

        lock.withLock {
            state = .idle
        }

        guard let dir, let master else { return nil }

        var isoVideoMap: [String: String] = [:]
        for writer in isoVideos.values {
            isoVideoMap[writer.name] = writer.fileURL.path
        }

        var audioMap: [String: String] = [:]
        for (name, file) in audioStems {
            audioMap[name] = file.url.path
        }

        let manifest = RecordedSessionManifest(
            sessionDirectoryPath: dir.path,
            masterVideoPath: master.fileURL.path,
            masterAudioPath: audioMap["Master"],
            isolatedVideoPaths: isoVideoMap,
            isolatedAudioPaths: audioMap,
            orientation: capturedOrientation,
            resolution: capturedConfig.resolution,
            codec: capturedConfig.codec,
            startedAt: startDate,
            endedAt: Date(),
            durationSeconds: max(0, durationSec)
        )

        let manifestURL = dir.appendingPathComponent("session_manifest.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(manifest) {
            try? data.write(to: manifestURL, options: [.atomic])
        }

        return manifest
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw
            .components(separatedBy: allowed.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "_")
        return cleaned.isEmpty ? "Track" : cleaned
    }
}
