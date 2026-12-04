import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import StreamRangerCore
import Testing
@testable import StreamRangerStreaming

@Suite("StreamRangerStreaming Tests")
struct StreamRangerStreamingTests {

    @Test("AMF0Encoder and AMF0Decoder round-trip RTMP connect/publish commands")
    func testAMF0RoundTrip() {
        let encoder = AMF0Encoder()
        let decoder = AMF0Decoder()

        let values: [AMF0Value] = [
            .string("connect"),
            .number(1.0),
            .object([
                ("app", .string("live2")),
                ("fpad", .boolean(false)),
                ("videoCodecs", .number(252))
            ]),
            .null
        ]

        let bytes = encoder.encode(values)
        let decoded = decoder.decodeAll(bytes)
        #expect(decoded == values)
    }

    @Test("FLVMuxer generates spec-compliant AVC and AAC sequence headers and tags")
    func testFLVMuxer() {
        let muxer = FLVMuxer()
        let sps = Data([0x67, 0x64, 0x00, 0x29, 0xAC, 0xD9])
        let pps = Data([0x68, 0xEE, 0x3C, 0x80])

        let avcSeq = muxer.makeAVCSequenceHeader(sps: sps, pps: pps)
        #expect(avcSeq[0] == 0x17)
        #expect(avcSeq[1] == 0x00)
        #expect(avcSeq[5] == 0x01) // configurationVersion

        let keyTag = muxer.makeAVCVideoTag(avccData: Data([0x00, 0x00, 0x00, 0x02, 0x65, 0x88]), isKeyframe: true)
        #expect(keyTag[0] == 0x17)
        #expect(keyTag[1] == 0x01)

        let asc = muxer.makeAACAudioSpecificConfig(sampleRate: 48_000, channels: 2)
        #expect(asc == Data([0x11, 0x90]))

        let aacSeq = muxer.makeAACSequenceHeader(audioSpecificConfig: asc)
        #expect(aacSeq == Data([0xAF, 0x00, 0x11, 0x90]))
    }

    @Test("RTMPEndpoint parses rtmp and rtmps platform URLs and normalizes YouTube RTMPS hostname")
    func testRTMPEndpointParsing() {
        let yt = RTMPEndpoint(rtmpURL: "rtmps://a.rtmp.youtube.com/live2", streamKey: "abcd-1234")
        #expect(yt != nil)
        #expect(yt?.useTLS == true)
        #expect(yt?.host == "a.rtmps.youtube.com")
        #expect(yt?.tcURL == "rtmps://a.rtmps.youtube.com/live2")
        #expect(yt?.port == 443)
        #expect(yt?.app == "live2")
        #expect(yt?.streamKey == "abcd-1234")

        let local = RTMPEndpoint(rtmpURL: "rtmp://127.0.0.1:1935/live", streamKey: "test")
        #expect(local?.useTLS == false)
        #expect(local?.port == 1935)
        #expect(local?.app == "live")
    }

    @Test("RTMPPublisher fails fast instead of hanging when target port refuses connection")
    func testRTMPPublisherFailsFastOnUnreachablePort() async {
        let publisher = RTMPPublisher(destinationID: UUID())
        let start = Date()
        do {
            try await publisher.start(rtmpURL: "rtmp://127.0.0.1:19999/live", streamKey: "test")
            Issue.record("Expected connection failure on unused port")
        } catch {
            let elapsed = Date().timeIntervalSince(start)
            #expect(elapsed < 4.0, "Expected fast failure, took \(elapsed)s")
            let tel = await publisher.currentTelemetry()
            #expect(tel.state == .error)
            #expect(tel.lastError != nil)
        }
    }

    @Test("HardwareEncoder emits real H.264 SPS/PPS and keyframe NALUs from VideoToolbox")
    func testHardwareEncoderVideoToolbox() async throws {
        let encoder = HardwareEncoder()
        try encoder.configure(width: 640, height: 360, fps: 30, videoBitrateKbps: 1500)
        defer { encoder.stop() }

        let received = LockedPackets()
        _ = encoder.addConsumer { packet in
            received.append(packet)
        }

        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 640, 360, kCVPixelFormatType_32BGRA, nil, &pb)
        let buffer = pb!

        for i in 0..<5 {
            encoder.encodeVideo(pixelBuffer: buffer, pts: CMTime(seconds: Double(i) / 30.0, preferredTimescale: 90_000))
        }

        try await Task.sleep(nanoseconds: 350_000_000)

        let packets = received.snapshot()
        let hasConfig = packets.contains { if case .videoConfig = $0 { return true }; return false }
        let hasKeyframe = packets.contains { if case .videoFrame(_, let key, _, _) = $0 { return key }; return false }
        #expect(hasConfig)
        #expect(hasKeyframe)
    }

    @Test("UnifiedChatService deduplicates messages across Kick, YouTube, and LinkedIn")
    func testUnifiedChatService() async {
        let chat = UnifiedChatService()
        let m1 = UnifiedChatMessage(externalID: "abc", platform: .youtube, authorName: "Alice", text: "Hello!")
        let dup = UnifiedChatMessage(externalID: "abc", platform: .youtube, authorName: "Alice", text: "Hello!")
        let m2 = UnifiedChatMessage(externalID: "abc", platform: .kick, authorName: "Bob", text: "Same ID different platform")

        await chat.ingest(m1)
        await chat.ingest(dup)
        await chat.ingest(m2)

        let all = await chat.allMessages()
        #expect(all.count == 2)

        // Verify Kick Pusher JSON parser
        let kickRaw = #"{"event":"App\\Events\\ChatMessageEvent","data":"{\"id\":\"k-99\",\"content\":\"LFG!\",\"sender\":{\"username\":\"KickFan\"}}"}"#
        let parsed = KickChatAdapter.parsePusherMessage(kickRaw)
        #expect(parsed?.platform == .kick)
        #expect(parsed?.authorName == "KickFan")
        #expect(parsed?.text == "LFG!")
    }

    @Test("MultistreamEngine pushes valid H.264+AAC RTMP simultaneously to two local ffmpeg servers with independent stop")
    func testDualRTMPLoopbackWithFFmpeg() async throws {
        let ffmpegPath = "/opt/homebrew/bin/ffmpeg"
        let ffprobePath = "/opt/homebrew/bin/ffprobe"
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath),
              FileManager.default.isExecutableFile(atPath: ffprobePath) else {
            return
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamRangerRTMP-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let out1 = tmpDir.appendingPathComponent("dest1.flv")
        let out2 = tmpDir.appendingPathComponent("dest2.flv")

        func spawnFFmpegListener(port: Int, key: String, output: URL) throws -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ffmpegPath)
            p.arguments = [
                "-y", "-loglevel", "error",
                "-listen", "1",
                "-f", "flv",
                "-i", "rtmp://127.0.0.1:\(port)/live/\(key)",
                "-c", "copy",
                output.path
            ]
            try p.run()
            return p
        }

        let p1 = try spawnFFmpegListener(port: 19361, key: "s1", output: out1)
        let p2 = try spawnFFmpegListener(port: 19362, key: "s2", output: out2)
        defer {
            if p1.isRunning { p1.terminate() }
            if p2.isRunning { p2.terminate() }
        }

        // Wait briefly for ffmpeg TCP sockets to bind
        try await Task.sleep(nanoseconds: 400_000_000)

        let engine = MultistreamEngine()
        await engine.configureEncoding(size: CGSize(width: 640, height: 360), fps: 30, videoBitrateKbps: 1200)

        let dest1 = StreamDestination(name: "Local 1", platform: .customRTMP, rtmpURL: "rtmp://127.0.0.1:19361/live")
        let dest2 = StreamDestination(name: "Local 2", platform: .customRTMP, rtmpURL: "rtmp://127.0.0.1:19362/live")

        try await engine.startDestination(dest1, streamKey: "s1")
        try await engine.startDestination(dest2, streamKey: "s2")

        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 640, 360, kCVPixelFormatType_32BGRA, nil, &pb)
        let buffer = pb!
        let audioFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let audioBuf = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: 1024)!
        audioBuf.frameLength = 1024

        // Push 20 frames to BOTH destinations
        for i in 0..<20 {
            engine.submitVideoFrame(buffer, pts: CMTime(seconds: Double(i) / 30.0, preferredTimescale: 90_000))
            engine.submitAudioBuffer(audioBuf)
            try await Task.sleep(nanoseconds: 33_000_000)
        }

        // Stop destination #1 independently while destination #2 keeps streaming!
        await engine.stopDestination(id: dest1.id)
        let telAfterStop1 = await engine.currentTelemetry()
        #expect(telAfterStop1[dest1.id]?.state == .idle)
        #expect(telAfterStop1[dest2.id]?.state == .live)

        // Push 20 more frames to destination #2 alone
        for i in 20..<40 {
            engine.submitVideoFrame(buffer, pts: CMTime(seconds: Double(i) / 30.0, preferredTimescale: 90_000))
            engine.submitAudioBuffer(audioBuf)
            try await Task.sleep(nanoseconds: 33_000_000)
        }

        await engine.stopAll()
        try await Task.sleep(nanoseconds: 500_000_000)

        #expect(FileManager.default.fileExists(atPath: out1.path))
        #expect(FileManager.default.fileExists(atPath: out2.path))

        let size1 = (try? FileManager.default.attributesOfItem(atPath: out1.path)[.size] as? Int) ?? 0
        let size2 = (try? FileManager.default.attributesOfItem(atPath: out2.path)[.size] as? Int) ?? 0
        #expect(size1 > 1000, "Expected non-trivial FLV output on dest1 (got \(size1) bytes)")
        #expect(size2 > size1, "Expected dest2 to continue receiving frames after dest1 stopped (\(size2) vs \(size1))")

        // Verify ffprobe recognizes valid H.264 video & AAC audio codecs
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: ffprobePath)
        probe.arguments = ["-v", "error", "-show_entries", "stream=codec_name", "-of", "csv=p=0", out2.path]
        let pipe = Pipe()
        probe.standardOutput = pipe
        try probe.run()
        probe.waitUntilExit()
        let codecs = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(codecs.contains("h264"), "Expected h264 stream in RTMP output, got: \(codecs)")
        #expect(codecs.contains("aac"), "Expected aac stream in RTMP output, got: \(codecs)")
    }
}

private final class LockedPackets: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [EncodedMediaPacket] = []

    func append(_ p: EncodedMediaPacket) {
        lock.withLock { list.append(p) }
    }

    func snapshot() -> [EncodedMediaPacket] {
        lock.withLock { list }
    }
}
