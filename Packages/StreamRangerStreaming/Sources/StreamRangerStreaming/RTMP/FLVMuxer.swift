import Foundation

/// Constructs FLV Video & Audio tag payloads suitable for RTMP Media Messages (type 8 & 9).
public struct FLVMuxer: Sendable {
    public init() {}

    /// Builds an AVC Sequence Header (AVCDecoderConfigurationRecord) FLV video payload.
    public func makeAVCSequenceHeader(sps: Data, pps: Data) -> Data {
        var payload = Data()
        // FrameType=1 (keyframe), CodecID=7 (AVC) -> 0x17
        payload.append(0x17)
        // AVCPacketType=0 (sequence header)
        payload.append(0x00)
        // CompositionTime=0 (3 bytes)
        payload.append(contentsOf: [0x00, 0x00, 0x00])

        // AVCDecoderConfigurationRecord
        payload.append(0x01) // configurationVersion
        payload.append(sps.count > 1 ? sps[1] : 0x64) // AVCProfileIndication
        payload.append(sps.count > 2 ? sps[2] : 0x00) // profile_compatibility
        payload.append(sps.count > 3 ? sps[3] : 0x29) // AVCLevelIndication
        payload.append(0xFF) // lengthSizeMinusOne = 3 (4-byte NALU lengths)

        // SPS
        payload.append(0xE1) // numOfSequenceParameterSets = 1
        var spsLen = UInt16(sps.count).bigEndian
        withUnsafeBytes(of: &spsLen) { payload.append(contentsOf: $0) }
        payload.append(sps)

        // PPS
        payload.append(0x01) // numOfPictureParameterSets = 1
        var ppsLen = UInt16(pps.count).bigEndian
        withUnsafeBytes(of: &ppsLen) { payload.append(contentsOf: $0) }
        payload.append(pps)

        return payload
    }

    /// Builds an AVC NALU FLV video payload from AVCC length-prefixed NALU bytes.
    public func makeAVCVideoTag(avccData: Data, isKeyframe: Bool, compositionTimeMs: Int32 = 0) -> Data {
        var payload = Data(capacity: 5 + avccData.count)
        payload.append(isKeyframe ? 0x17 : 0x27)
        payload.append(0x01) // AVCPacketType=1 (NALU)
        let cts = UInt32(bitPattern: compositionTimeMs)
        payload.append(UInt8((cts >> 16) & 0xFF))
        payload.append(UInt8((cts >> 8) & 0xFF))
        payload.append(UInt8(cts & 0xFF))
        payload.append(avccData)
        return payload
    }

    /// Builds a 2-byte AudioSpecificConfig for AAC-LC.
    public func makeAACAudioSpecificConfig(sampleRate: Int = 48_000, channels: Int = 2) -> Data {
        let freqIndex: UInt8
        switch sampleRate {
        case 96_000: freqIndex = 0
        case 88_200: freqIndex = 1
        case 64_000: freqIndex = 2
        case 48_000: freqIndex = 3
        case 44_100: freqIndex = 4
        case 32_000: freqIndex = 5
        case 24_000: freqIndex = 6
        case 22_050: freqIndex = 7
        case 16_000: freqIndex = 8
        default: freqIndex = 3
        }
        let audioObjectType: UInt8 = 2 // AAC-LC
        let channelConfig = UInt8(max(1, min(7, channels)))
        let byte1 = (audioObjectType << 3) | (freqIndex >> 1)
        let byte2 = ((freqIndex & 0x01) << 7) | (channelConfig << 3)
        return Data([byte1, byte2])
    }

    /// Builds an FLV AAC Sequence Header payload.
    public func makeAACSequenceHeader(audioSpecificConfig: Data) -> Data {
        var payload = Data(capacity: 2 + audioSpecificConfig.count)
        payload.append(0xAF) // SoundFormat=10 (AAC), Rate=3 (44kHz flag), Size=1 (16-bit), Type=1 (Stereo)
        payload.append(0x00) // AACPacketType=0 (sequence header)
        payload.append(audioSpecificConfig)
        return payload
    }

    /// Builds an FLV AAC Raw Audio Frame payload.
    public func makeAACRawAudioTag(rawAACFrame: Data) -> Data {
        var payload = Data(capacity: 2 + rawAACFrame.count)
        payload.append(0xAF)
        payload.append(0x01) // AACPacketType=1 (raw)
        payload.append(rawAACFrame)
        return payload
    }
}
