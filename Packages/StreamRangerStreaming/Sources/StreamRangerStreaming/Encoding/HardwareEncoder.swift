@preconcurrency import AVFoundation
@preconcurrency import AudioToolbox
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import VideoToolbox

public enum EncodedMediaPacket: Sendable {
    case videoConfig(sps: Data, pps: Data, width: Int, height: Int)
    case videoFrame(avccData: Data, isKeyframe: Bool, timestampMs: UInt32, compositionTimeMs: Int32)
    case audioConfig(audioSpecificConfig: Data, sampleRate: Int, channels: Int)
    case audioFrame(rawAAC: Data, timestampMs: UInt32)
}

/// Hardware-accelerated Apple Silicon H.264 (VideoToolbox) + AAC-LC (AudioToolbox) encoder
/// performing a single encode pass that fans out to all active RTMP multistream destinations.
public final class HardwareEncoder: @unchecked Sendable {
    private let lock = NSLock()
    private let encodeQueue = DispatchQueue(label: "com.streamranger.streaming.encoder", qos: .userInteractive)

    private var videoSession: VTCompressionSession?
    private var videoWidth = 1920
    private var videoHeight = 1080
    private var videoBitrateBps = 6_000_000
    private var targetFPS: Double = 30.0
    private var forceNextKeyframeFlag = true

    private var cachedSPS: Data?
    private var cachedPPS: Data?
    private var firstPTSSeconds: Double?

    private var audioConverter: AudioConverterRef?
    private var audioSampleRate: Int = 48_000
    private var audioChannels: Int = 2
    private var audioBitrateBps: Int = 160_000
    private var cachedAudioConfig: Data?
    private var audioAccumulator: [Float] = []
    private var audioSamplesEncoded: UInt64 = 0

    private var packetConsumers: [UUID: @Sendable (EncodedMediaPacket) -> Void] = [:]
    private let flvMuxer = FLVMuxer()

    public init() {}

    deinit {
        stop()
    }

    @discardableResult
    public func addConsumer(_ handler: @escaping @Sendable (EncodedMediaPacket) -> Void) -> UUID {
        let id = UUID()
        let configs = lock.withLock { () -> [EncodedMediaPacket] in
            packetConsumers[id] = handler
            forceNextKeyframeFlag = true
            var list: [EncodedMediaPacket] = []
            if let sps = cachedSPS, let pps = cachedPPS {
                list.append(.videoConfig(sps: sps, pps: pps, width: videoWidth, height: videoHeight))
            }
            if let asc = cachedAudioConfig {
                list.append(.audioConfig(audioSpecificConfig: asc, sampleRate: audioSampleRate, channels: audioChannels))
            }
            return list
        }
        for packet in configs {
            handler(packet)
        }
        return id
    }

    public func removeConsumer(_ id: UUID) {
        _ = lock.withLock {
            packetConsumers.removeValue(forKey: id)
        }
    }

    public func requestKeyframe() {
        lock.withLock {
            forceNextKeyframeFlag = true
        }
    }

    public func configure(
        width: Int,
        height: Int,
        fps: Double = 30.0,
        videoBitrateKbps: Int = 6000,
        audioBitrateKbps: Int = 160,
        audioSampleRate: Int = 48_000
    ) throws {
        stop()

        videoWidth = width
        videoHeight = height
        targetFPS = fps
        videoBitrateBps = videoBitrateKbps * 1000
        audioBitrateBps = audioBitrateKbps * 1000
        self.audioSampleRate = audioSampleRate > 0 ? audioSampleRate : 48_000
        firstPTSSeconds = nil
        audioSamplesEncoded = 0
        audioAccumulator.removeAll(keepingCapacity: true)

        try setupVideoSession()
        try setupAudioConverter()

        let asc = flvMuxer.makeAACAudioSpecificConfig(sampleRate: self.audioSampleRate, channels: audioChannels)
        lock.withLock {
            cachedAudioConfig = asc
        }
        broadcast(.audioConfig(audioSpecificConfig: asc, sampleRate: self.audioSampleRate, channels: audioChannels))
    }

    public func stop() {
        encodeQueue.sync {
            if let session = videoSession {
                VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
                VTCompressionSessionInvalidate(session)
                videoSession = nil
            }
            if let converter = audioConverter {
                AudioConverterDispose(converter)
                audioConverter = nil
            }
        }
    }

    public func encodeVideo(pixelBuffer: CVPixelBuffer, pts: CMTime) {
        let shouldForce = lock.withLock { () -> Bool in
            guard !packetConsumers.isEmpty else { return false }
            let f = forceNextKeyframeFlag
            forceNextKeyframeFlag = false
            return f
        }

        encodeQueue.async { [weak self] in
            guard let self, let session = self.videoSession else { return }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            if width != self.videoWidth || height != self.videoHeight {
                try? self.recreateVideoSession(width: width, height: height)
            }
            guard let activeSession = self.videoSession else { return }

            var frameProps: CFDictionary?
            if shouldForce {
                frameProps = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
            }

            let duration = CMTime(seconds: 1.0 / max(1, self.targetFPS), preferredTimescale: 90_000)
            VTCompressionSessionEncodeFrame(
                activeSession,
                imageBuffer: pixelBuffer,
                presentationTimeStamp: pts,
                duration: duration,
                frameProperties: frameProps,
                infoFlagsOut: nil
            ) { [weak self] status, _, sampleBuffer in
                guard status == noErr, let sampleBuffer, let self else { return }
                self.handleEncodedVideo(sampleBuffer)
            }
        }
    }

    public func encodeAudio(buffer: AVAudioPCMBuffer) {
        let hasConsumers = lock.withLock { !packetConsumers.isEmpty }
        guard hasConsumers else { return }
        guard let floatData = buffer.floatChannelData else { return }

        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0 else { return }

        var interleaved = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            interleaved[i * 2] = floatData[0][i]
            interleaved[i * 2 + 1] = channels > 1 ? floatData[1][i] : floatData[0][i]
        }

        encodeQueue.async { [weak self] in
            guard let self else { return }
            self.audioAccumulator.append(contentsOf: interleaved)
            let samplesPerAACFrame = 1024 * 2 // 1024 stereo frames
            while self.audioAccumulator.count >= samplesPerAACFrame {
                let chunk = Array(self.audioAccumulator.prefix(samplesPerAACFrame))
                self.audioAccumulator.removeFirst(samplesPerAACFrame)
                self.encodeSingleAACFrame(interleavedStereo: chunk)
            }
        }
    }

    // MARK: - Private VideoToolbox Setup

    private func recreateVideoSession(width: Int, height: Int) throws {
        if let session = videoSession {
            VTCompressionSessionInvalidate(session)
            videoSession = nil
        }
        videoWidth = width
        videoHeight = height
        try setupVideoSession()
    }

    private func setupVideoSession() throws {
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(videoWidth),
            height: Int32(videoHeight),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )

        guard status == noErr, let created = session else {
            throw NSError(domain: "StreamRanger.Encoder", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to create VTCompressionSession (\(status))."])
        }

        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: videoBitrateBps))
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: targetFPS))
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: Int(targetFPS * 2)))
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 2.0))

        let byteLimit = videoBitrateBps / 8 * 2
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_DataRateLimits, value: [byteLimit, 2] as CFArray)

        VTCompressionSessionPrepareToEncodeFrames(created)
        videoSession = created
    }

    private func handleEncodedVideo(_ sampleBuffer: CMSampleBuffer) {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        let isKeyframe = !notSync

        if isKeyframe, let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) {
            if let (sps, pps) = extractSPSPPS(from: formatDesc) {
                let changed = lock.withLock { () -> Bool in
                    let isNew = cachedSPS != sps || cachedPPS != pps
                    cachedSPS = sps
                    cachedPPS = pps
                    return isNew
                }
                if changed || isKeyframe {
                    broadcast(.videoConfig(sps: sps, pps: pps, width: videoWidth, height: videoHeight))
                }
            }
        }

        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let ptr = dataPointer, totalLength > 0 else { return }

        let avccData = Data(bytes: ptr, count: totalLength)
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let timestampMs = normalizedTimestampMs(ptsSeconds: pts)
        broadcast(.videoFrame(avccData: avccData, isKeyframe: isKeyframe, timestampMs: timestampMs, compositionTimeMs: 0))
    }

    private func extractSPSPPS(from formatDesc: CMFormatDescription) -> (Data, Data)? {
        var spsPtr: UnsafePointer<UInt8>?
        var spsSize = 0
        var ppsPtr: UnsafePointer<UInt8>?
        var ppsSize = 0

        let s1 = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            formatDesc,
            parameterSetIndex: 0,
            parameterSetPointerOut: &spsPtr,
            parameterSetSizeOut: &spsSize,
            parameterSetCountOut: nil,
            nalUnitHeaderLengthOut: nil
        )
        let s2 = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            formatDesc,
            parameterSetIndex: 1,
            parameterSetPointerOut: &ppsPtr,
            parameterSetSizeOut: &ppsSize,
            parameterSetCountOut: nil,
            nalUnitHeaderLengthOut: nil
        )
        guard s1 == noErr, s2 == noErr, let spsPtr, let ppsPtr else { return nil }
        return (Data(bytes: spsPtr, count: spsSize), Data(bytes: ppsPtr, count: ppsSize))
    }

    // MARK: - Private AudioToolbox AAC Setup

    private func setupAudioConverter() throws {
        var inDesc = AudioStreamBasicDescription(
            mSampleRate: Float64(audioSampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: UInt32(audioChannels),
            mBitsPerChannel: 32,
            mReserved: 0
        )

        var outDesc = AudioStreamBasicDescription(
            mSampleRate: Float64(audioSampleRate),
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(audioChannels),
            mBitsPerChannel: 0,
            mReserved: 0
        )

        var converter: AudioConverterRef?
        let status = AudioConverterNew(&inDesc, &outDesc, &converter)
        guard status == noErr, let created = converter else {
            throw NSError(domain: "StreamRanger.AudioEncoder", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to create AAC AudioConverter (\(status))."])
        }

        var bitrate = UInt32(audioBitrateBps)
        AudioConverterSetProperty(
            created,
            kAudioConverterEncodeBitRate,
            UInt32(MemoryLayout<UInt32>.size),
            &bitrate
        )
        audioConverter = created
    }

    private final class PCMBox {
        let data: Data
        var consumed = false
        init(data: Data) { self.data = data }
    }

    private func encodeSingleAACFrame(interleavedStereo: [Float]) {
        guard let converter = audioConverter else { return }

        let pcmData = interleavedStereo.withUnsafeBufferPointer { ptr in
            Data(buffer: ptr)
        }
        let box = PCMBox(data: pcmData)
        let unmanagedBox = Unmanaged.passRetained(box)
        defer { unmanagedBox.release() }

        var outputBytes = [UInt8](repeating: 0, count: 4096)
        var packetDesc = AudioStreamPacketDescription()
        var outputPacketCount: UInt32 = 1

        let status: OSStatus = outputBytes.withUnsafeMutableBytes { outRawPtr in
            var outBufferList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(audioChannels),
                    mDataByteSize: UInt32(outRawPtr.count),
                    mData: outRawPtr.baseAddress
                )
            )

            return AudioConverterFillComplexBuffer(
                converter,
                { _, ioNumberDataPackets, ioData, _, inUserData in
                    guard let inUserData else {
                        ioNumberDataPackets.pointee = 0
                        return noErr
                    }
                    let box = Unmanaged<PCMBox>.fromOpaque(inUserData).takeUnretainedValue()
                    if box.consumed {
                        ioNumberDataPackets.pointee = 0
                        return -50
                    }
                    box.consumed = true
                    box.data.withUnsafeBytes { raw in
                        ioData.pointee.mNumberBuffers = 1
                        ioData.pointee.mBuffers.mNumberChannels = 2
                        ioData.pointee.mBuffers.mDataByteSize = UInt32(raw.count)
                        ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: raw.baseAddress)
                    }
                    ioNumberDataPackets.pointee = 1024
                    return noErr
                },
                unmanagedBox.toOpaque(),
                &outputPacketCount,
                &outBufferList,
                &packetDesc
            )
        }

        if (status == noErr || status == -50), outputPacketCount > 0, packetDesc.mDataByteSize > 0 {
            let start = Int(packetDesc.mStartOffset)
            let count = Int(packetDesc.mDataByteSize)
            let rawAAC = Data(outputBytes[start..<(start + count)])
            let tsMs = UInt32((audioSamplesEncoded * 1000) / UInt64(audioSampleRate))
            audioSamplesEncoded += 1024
            broadcast(.audioFrame(rawAAC: rawAAC, timestampMs: tsMs))
        }
    }

    private func normalizedTimestampMs(ptsSeconds: Double) -> UInt32 {
        let origin = lock.withLock { () -> Double in
            if let existing = firstPTSSeconds {
                return existing
            }
            firstPTSSeconds = ptsSeconds
            return ptsSeconds
        }
        return UInt32(max(0, (ptsSeconds - origin) * 1000.0))
    }

    private func broadcast(_ packet: EncodedMediaPacket) {
        let consumers = lock.withLock { Array(packetConsumers.values) }
        for consumer in consumers {
            consumer(packet)
        }
    }
}
