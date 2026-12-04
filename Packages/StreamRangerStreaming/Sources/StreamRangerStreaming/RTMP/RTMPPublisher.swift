import Foundation
import Network
import StreamRangerCore

public struct RTMPEndpoint: Sendable {
    public let host: String
    public let port: UInt16
    public let useTLS: Bool
    public let app: String
    public let tcURL: String
    public let streamKey: String

    public init?(rtmpURL: String, streamKey: String) {
        let trimmed = rtmpURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "rtmp" || scheme == "rtmps",
              var host = url.host,
              !host.isEmpty else {
            return nil
        }

        self.useTLS = (scheme == "rtmps")
        // Normalize YouTube's common rtmp->rtmps hostname typo so TLS SAN verification succeeds
        if useTLS && (host.lowercased() == "a.rtmp.youtube.com" || host.lowercased() == "b.rtmp.youtube.com") {
            host = host.replacingOccurrences(of: ".rtmp.youtube.com", with: ".rtmps.youtube.com", options: .caseInsensitive)
        }

        let defaultPort: UInt16 = useTLS ? 443 : 1935
        self.port = UInt16(url.port ?? Int(defaultPort))
        self.host = host

        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.app = path.isEmpty ? "live" : path
        if self.port == defaultPort {
            self.tcURL = "\(scheme)://\(host)/\(self.app)"
        } else {
            self.tcURL = "\(scheme)://\(host):\(self.port)/\(self.app)"
        }
        self.streamKey = streamKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Pure Swift 6 RTMP 1.0 / RTMPS publisher built on Apple's Network.framework.
/// Designed for independent per-destination start/stop inside `MultistreamEngine`.
public actor RTMPPublisher {
    public let destinationID: UUID

    private let amfEncoder = AMF0Encoder()
    private let amfDecoder = AMF0Decoder()
    private let flvMuxer = FLVMuxer()
    private let networkQueue = DispatchQueue(label: "com.streamranger.rtmp.net", qos: .userInitiated)

    private var connection: NWConnection?
    private var endpoint: RTMPEndpoint?
    private var telemetry: DestinationTelemetry
    private var telemetryHandler: (@Sendable (DestinationTelemetry) -> Void)?

    private var outChunkSize: Int = 4096
    private var messageStreamID: UInt32 = 1
    private var hasSentVideoConfig = false
    private var hasSentAudioConfig = false
    private var hasSentFirstKeyframe = false
    private var baseTimestampMs: UInt32?
    private var lastVideoConfig: (sps: Data, pps: Data, width: Int, height: Int)?
    private var lastAudioConfig: (asc: Data, sampleRate: Int, channels: Int)?

    private var readBuffer = Data()
    private var controlReadTask: Task<Void, Never>?
    private var framesSentInWindow = 0
    private var bytesSentInWindow: UInt64 = 0
    private var lastTelemetrySample = Date()
    private var isPublishing = false

    public init(destinationID: UUID, onTelemetry: (@Sendable (DestinationTelemetry) -> Void)? = nil) {
        self.destinationID = destinationID
        self.telemetry = DestinationTelemetry(destinationID: destinationID)
        self.telemetryHandler = onTelemetry
    }

    public func currentTelemetry() -> DestinationTelemetry {
        telemetry
    }

    public func start(rtmpURL: String, streamKey: String) async throws {
        await stop()

        guard let parsed = RTMPEndpoint(rtmpURL: rtmpURL, streamKey: streamKey) else {
            updateTelemetry {
                $0.state = .error
                $0.lastError = "Invalid RTMP/RTMPS URL: \(rtmpURL)"
            }
            throw NSError(domain: "StreamRanger.RTMP", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid RTMP URL"])
        }

        self.endpoint = parsed
        self.hasSentVideoConfig = false
        self.hasSentAudioConfig = false
        self.hasSentFirstKeyframe = false
        self.baseTimestampMs = nil
        self.readBuffer.removeAll(keepingCapacity: true)

        updateTelemetry {
            $0.state = .connecting
            $0.lastError = nil
            $0.bytesSent = 0
            $0.droppedFrames = 0
            $0.bitrateKbps = 0
            $0.fps = 0
            $0.startedAt = nil
        }

        let params: NWParameters = parsed.useTLS ? .tls : .tcp
        if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.noDelay = true
            tcp.connectionTimeout = 10
        }

        let nwEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(parsed.host),
            port: NWEndpoint.Port(rawValue: parsed.port)!
        )
        let conn = NWConnection(to: nwEndpoint, using: params)
        self.connection = conn

        do {
            try await waitUntilReady(conn)
            try await performHandshake(conn)
            try await performRTMPConnectAndPublish(conn, endpoint: parsed)

            self.isPublishing = true
            self.lastTelemetrySample = Date()
            self.framesSentInWindow = 0
            self.bytesSentInWindow = 0

            updateTelemetry {
                $0.state = .live
                $0.startedAt = Date()
                $0.lastError = nil
            }

            if let vc = lastVideoConfig {
                await sendVideoConfig(sps: vc.sps, pps: vc.pps)
            }
            if let ac = lastAudioConfig {
                await sendAudioConfig(asc: ac.asc)
            }

            startControlReadLoop(on: conn)
        } catch {
            controlReadTask?.cancel()
            controlReadTask = nil
            conn.cancel()
            self.connection = nil
            self.isPublishing = false
            updateTelemetry {
                $0.state = .error
                $0.lastError = error.localizedDescription
            }
            throw error
        }
    }

    public func stop() async {
        controlReadTask?.cancel()
        controlReadTask = nil
        let wasActive = isPublishing || connection != nil
        isPublishing = false
        if wasActive {
            updateTelemetry { $0.state = .stopping }
        }
        if let conn = connection {
            if wasActive, let ep = endpoint {
                let unpublish = amfEncoder.encode([.string("FCUnpublish"), .number(6), .null, .string(ep.streamKey)])
                try? await sendRaw(buildChunkedMessage(csid: 3, timestamp: 0, typeID: 20, streamID: 0, payload: unpublish), on: conn)
            }
            conn.cancel()
            connection = nil
        }
        hasSentVideoConfig = false
        hasSentAudioConfig = false
        hasSentFirstKeyframe = false
        baseTimestampMs = nil
        updateTelemetry {
            $0.state = .idle
            $0.bitrateKbps = 0
            $0.fps = 0
            $0.startedAt = nil
        }
    }

    public func sendPacket(_ packet: EncodedMediaPacket) async {
        switch packet {
        case .videoConfig(let sps, let pps, let width, let height):
            lastVideoConfig = (sps, pps, width, height)
            if isPublishing && !hasSentVideoConfig {
                await sendVideoConfig(sps: sps, pps: pps)
            }

        case .audioConfig(let asc, let sampleRate, let channels):
            lastAudioConfig = (asc, sampleRate, channels)
            if isPublishing && !hasSentAudioConfig {
                await sendAudioConfig(asc: asc)
            }

        case .videoFrame(let avcc, let isKeyframe, let tsMs, let ctsMs):
            guard isPublishing, let conn = connection else { return }
            if !hasSentVideoConfig, let vc = lastVideoConfig {
                await sendVideoConfig(sps: vc.sps, pps: vc.pps)
            }
            if !hasSentFirstKeyframe {
                guard isKeyframe else { return }
                hasSentFirstKeyframe = true
            }
            let relTs = relativeTimestamp(tsMs)
            let flv = flvMuxer.makeAVCVideoTag(avccData: avcc, isKeyframe: isKeyframe, compositionTimeMs: ctsMs)
            let bytes = buildChunkedMessage(csid: 6, timestamp: relTs, typeID: 9, streamID: messageStreamID, payload: flv)
            do {
                try await sendRaw(bytes, on: conn)
                recordSent(byteCount: bytes.count, isVideoFrame: true)
            } catch {
                await handleSendFailure(error)
            }

        case .audioFrame(let rawAAC, let tsMs):
            guard isPublishing, let conn = connection else { return }
            if !hasSentAudioConfig, let ac = lastAudioConfig {
                await sendAudioConfig(asc: ac.asc)
            }
            guard hasSentFirstKeyframe else { return }
            let relTs = relativeTimestamp(tsMs)
            let flv = flvMuxer.makeAACRawAudioTag(rawAACFrame: rawAAC)
            let bytes = buildChunkedMessage(csid: 4, timestamp: relTs, typeID: 8, streamID: messageStreamID, payload: flv)
            do {
                try await sendRaw(bytes, on: conn)
                recordSent(byteCount: bytes.count, isVideoFrame: false)
            } catch {
                await handleSendFailure(error)
            }
        }
    }

    // MARK: - Handshake & RTMP Control

    private func startControlReadLoop(on conn: NWConnection) {
        controlReadTask?.cancel()
        controlReadTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let chunk = try await self?.receiveChunk(minLength: 1, maxLength: 4096, on: conn) ?? Data()
                    if chunk.isEmpty { break }
                    // Respond to RTMP Ping Request (User Control Message type 4, event 0x0006)
                    if let self, let pingTimestamp = Self.extractPingTimestamp(from: chunk) {
                        var pong = Data([0x00, 0x07])
                        pong.append(pingTimestamp)
                        let msg = self.buildChunkedMessage(csid: 2, timestamp: 0, typeID: 4, streamID: 0, payload: pong)
                        try? await self.sendRaw(msg, on: conn)
                    }
                } catch {
                    if let self {
                        await self.handleSendFailure(error)
                    }
                    break
                }
            }
        }
    }

    private static func extractPingTimestamp(from data: Data) -> Data? {
        // Minimal fast scan for Type 0 chunk header on csid=2, typeID=4 (User Control), length=6, event=0x0006
        guard data.count >= 18 else { return nil }
        for i in 0...(data.count - 18) {
            if (data[i] & 0xC0) == 0x00,
               (data[i] & 0x3F) == 2,
               data[i + 4] == 0, data[i + 5] == 0, data[i + 6] == 6,
               data[i + 7] == 4,
               data[i + 12] == 0x00, data[i + 13] == 0x06 {
                return Data(data[(i + 14)..<(i + 18)])
            }
        }
        return nil
    }

    private func waitUntilReady(_ conn: NWConnection, timeoutSeconds: Double = 10.0) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    let resumed = LockedFlag()
                    conn.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            if resumed.setIfFalse() {
                                continuation.resume()
                            }
                        case .waiting(let error):
                            if resumed.setIfFalse() {
                                conn.cancel()
                                continuation.resume(throwing: error)
                            }
                        case .failed(let error):
                            if resumed.setIfFalse() {
                                continuation.resume(throwing: error)
                            }
                        case .cancelled:
                            if resumed.setIfFalse() {
                                continuation.resume(throwing: CancellationError())
                            }
                        default:
                            break
                        }
                    }
                    conn.start(queue: self.networkQueue)
                }
            }

            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                conn.cancel()
                throw NSError(
                    domain: "StreamRanger.RTMP",
                    code: -4,
                    userInfo: [NSLocalizedDescriptionKey: "Connection timed out after \(Int(timeoutSeconds))s. Check RTMP URL & network."]
                )
            }

            try await group.next()
            group.cancelAll()
        }
    }

    private func performHandshake(_ conn: NWConnection) async throws {
        // C0 (1 byte = 0x03) + C1 (1536 bytes: 4-byte time, 4-byte zero, 1528 random)
        var c0c1 = Data(count: 1537)
        c0c1[0] = 0x03
        for i in 9..<1537 {
            c0c1[i] = UInt8.random(in: 0...255)
        }
        try await sendRaw(c0c1, on: conn)

        // Read S0 (1) + S1 (1536) + S2 (1536) = 3073 bytes
        let s0s1s2 = try await receiveExact(3073, on: conn)
        guard s0s1s2.first == 0x03 else {
            throw NSError(domain: "StreamRanger.RTMP", code: -2, userInfo: [NSLocalizedDescriptionKey: "Unsupported RTMP version from server."])
        }

        // Echo S1 back as C2
        let c2 = Data(s0s1s2[1..<1537])
        try await sendRaw(c2, on: conn)
    }

    private func performRTMPConnectAndPublish(_ conn: NWConnection, endpoint: RTMPEndpoint) async throws {
        // 1. Set Chunk Size = 4096
        var chunkPayload = Data(count: 4)
        var cs = UInt32(outChunkSize).bigEndian
        withUnsafeBytes(of: &cs) { chunkPayload.replaceSubrange(0..<4, with: $0) }
        try await sendRaw(buildChunkedMessage(csid: 2, timestamp: 0, typeID: 1, streamID: 0, payload: chunkPayload), on: conn)

        // 2. connect
        let connectObj: AMF0Value = .object([
            ("app", .string(endpoint.app)),
            ("flashVer", .string("FMLE/3.0 (compatible; StreamRanger/1.0)")),
            ("swfUrl", .string(endpoint.tcURL)),
            ("tcUrl", .string(endpoint.tcURL)),
            ("fpad", .boolean(false)),
            ("capabilities", .number(239)),
            ("audioCodecs", .number(3575)),
            ("videoCodecs", .number(252)),
            ("videoFunction", .number(1)),
            ("type", .string("nonprivate"))
        ])
        let connectPayload = amfEncoder.encode([.string("connect"), .number(1), connectObj])
        try await sendRaw(buildChunkedMessage(csid: 3, timestamp: 0, typeID: 20, streamID: 0, payload: connectPayload), on: conn)

        // Drain initial server response briefly so connect settles
        _ = try? await receiveAvailable(on: conn, timeoutNs: 350_000_000)

        // 3. releaseStream + FCPublish + createStream
        let streamName = endpoint.streamKey.isEmpty ? "stream" : endpoint.streamKey
        let releasePayload = amfEncoder.encode([.string("releaseStream"), .number(2), .null, .string(streamName)])
        try await sendRaw(buildChunkedMessage(csid: 3, timestamp: 0, typeID: 20, streamID: 0, payload: releasePayload), on: conn)

        let fcPublishPayload = amfEncoder.encode([.string("FCPublish"), .number(3), .null, .string(streamName)])
        try await sendRaw(buildChunkedMessage(csid: 3, timestamp: 0, typeID: 20, streamID: 0, payload: fcPublishPayload), on: conn)

        let createStreamPayload = amfEncoder.encode([.string("createStream"), .number(4), .null])
        try await sendRaw(buildChunkedMessage(csid: 3, timestamp: 0, typeID: 20, streamID: 0, payload: createStreamPayload), on: conn)

        _ = try? await receiveAvailable(on: conn, timeoutNs: 250_000_000)

        // 4. publish on streamID 1
        messageStreamID = 1
        let publishPayload = amfEncoder.encode([.string("publish"), .number(5), .null, .string(streamName), .string("live")])
        try await sendRaw(buildChunkedMessage(csid: 8, timestamp: 0, typeID: 20, streamID: messageStreamID, payload: publishPayload), on: conn)

        _ = try? await receiveAvailable(on: conn, timeoutNs: 200_000_000)

        // 5. @setDataFrame onMetaData
        let width = Double(lastVideoConfig?.width ?? 1920)
        let height = Double(lastVideoConfig?.height ?? 1080)
        let meta = amfEncoder.encode([
            .string("@setDataFrame"),
            .string("onMetaData"),
            .ecmaArray([
                ("width", .number(width)),
                ("height", .number(height)),
                ("videodatarate", .number(6000)),
                ("framerate", .number(30)),
                ("videocodecid", .number(7)),
                ("audiodatarate", .number(160)),
                ("audiosamplerate", .number(48000)),
                ("audiosamplesize", .number(16)),
                ("stereo", .boolean(true)),
                ("audiocodecid", .number(10)),
                ("encoder", .string("StreamRanger macOS Native"))
            ])
        ])
        try await sendRaw(buildChunkedMessage(csid: 4, timestamp: 0, typeID: 18, streamID: messageStreamID, payload: meta), on: conn)
    }

    private func sendVideoConfig(sps: Data, pps: Data) async {
        guard let conn = connection else { return }
        let flv = flvMuxer.makeAVCSequenceHeader(sps: sps, pps: pps)
        let bytes = buildChunkedMessage(csid: 6, timestamp: 0, typeID: 9, streamID: messageStreamID, payload: flv)
        if (try? await sendRaw(bytes, on: conn)) != nil {
            hasSentVideoConfig = true
        }
    }

    private func sendAudioConfig(asc: Data) async {
        guard let conn = connection else { return }
        let flv = flvMuxer.makeAACSequenceHeader(audioSpecificConfig: asc)
        let bytes = buildChunkedMessage(csid: 4, timestamp: 0, typeID: 8, streamID: messageStreamID, payload: flv)
        if (try? await sendRaw(bytes, on: conn)) != nil {
            hasSentAudioConfig = true
        }
    }

    // MARK: - Chunking & I/O

    public nonisolated func buildChunkedMessage(
        csid: UInt8,
        timestamp: UInt32,
        typeID: UInt8,
        streamID: UInt32,
        payload: Data,
        chunkSize: Int = 4096
    ) -> Data {
        var out = Data(capacity: payload.count + 32)
        let useExtended = timestamp >= 0x00FF_FFFF
        let headerTs: UInt32 = useExtended ? 0x00FF_FFFF : timestamp
        let length = UInt32(payload.count)

        // Type 0 chunk header (12 bytes + optional 4-byte extended timestamp)
        out.append(csid & 0x3F) // fmt=0
        out.append(UInt8((headerTs >> 16) & 0xFF))
        out.append(UInt8((headerTs >> 8) & 0xFF))
        out.append(UInt8(headerTs & 0xFF))
        out.append(UInt8((length >> 16) & 0xFF))
        out.append(UInt8((length >> 8) & 0xFF))
        out.append(UInt8(length & 0xFF))
        out.append(typeID)
        // streamID is little-endian in RTMP Type 0 header
        var leStreamID = streamID.littleEndian
        withUnsafeBytes(of: &leStreamID) { out.append(contentsOf: $0) }

        if useExtended {
            var ext = timestamp.bigEndian
            withUnsafeBytes(of: &ext) { out.append(contentsOf: $0) }
        }

        var offset = 0
        while offset < payload.count {
            let chunkLen = min(chunkSize, payload.count - offset)
            if offset > 0 {
                // Type 3 continuation header (fmt=3 -> 0xC0 | csid)
                out.append(0xC0 | (csid & 0x3F))
                if useExtended {
                    var ext = timestamp.bigEndian
                    withUnsafeBytes(of: &ext) { out.append(contentsOf: $0) }
                }
            }
            out.append(payload[offset..<(offset + chunkLen)])
            offset += chunkLen
        }
        return out
    }

    private func sendRaw(_ data: Data, on conn: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func receiveExact(_ count: Int, on conn: NWConnection) async throws -> Data {
        while readBuffer.count < count {
            let chunk = try await receiveChunk(minLength: 1, maxLength: max(4096, count - readBuffer.count), on: conn)
            readBuffer.append(chunk)
        }
        let result = Data(readBuffer.prefix(count))
        readBuffer.removeFirst(count)
        return result
    }

    private func receiveChunk(minLength: Int, maxLength: Int, on conn: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            conn.receive(minimumIncompleteLength: minLength, maximumLength: maxLength) { content, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let content, !content.isEmpty {
                    continuation.resume(returning: content)
                } else if isComplete {
                    continuation.resume(throwing: NSError(domain: "StreamRanger.RTMP", code: -3, userInfo: [NSLocalizedDescriptionKey: "RTMP server closed connection."]))
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    private func receiveAvailable(on conn: NWConnection, timeoutNs: UInt64) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                try await self.receiveChunk(minLength: 1, maxLength: 4096, on: conn)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: timeoutNs)
                return Data()
            }
            let first = try await group.next() ?? Data()
            group.cancelAll()
            return first
        }
    }

    private func relativeTimestamp(_ tsMs: UInt32) -> UInt32 {
        if let base = baseTimestampMs {
            return tsMs >= base ? (tsMs - base) : 0
        }
        baseTimestampMs = tsMs
        return 0
    }

    private func recordSent(byteCount: Int, isVideoFrame: Bool) {
        bytesSentInWindow += UInt64(byteCount)
        if isVideoFrame {
            framesSentInWindow += 1
        }
        let now = Date()
        let elapsed = now.timeIntervalSince(lastTelemetrySample)
        if elapsed >= 1.0 {
            let kbps = (Double(bytesSentInWindow) * 8.0 / 1000.0) / elapsed
            let fps = Double(framesSentInWindow) / elapsed
            let totalBytes = telemetry.bytesSent + bytesSentInWindow
            bytesSentInWindow = 0
            framesSentInWindow = 0
            lastTelemetrySample = now
            updateTelemetry {
                $0.bytesSent = totalBytes
                $0.bitrateKbps = kbps
                $0.fps = fps
            }
        }
    }

    private func handleSendFailure(_ error: Error) async {
        isPublishing = false
        connection?.cancel()
        connection = nil
        updateTelemetry {
            $0.state = .error
            $0.droppedFrames += 1
            $0.lastError = error.localizedDescription
        }
    }

    private func updateTelemetry(_ mutate: (inout DestinationTelemetry) -> Void) {
        mutate(&telemetry)
        telemetryHandler?(telemetry)
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func setIfFalse() -> Bool {
        lock.withLock {
            if flag { return false }
            flag = true
            return true
        }
    }
}
