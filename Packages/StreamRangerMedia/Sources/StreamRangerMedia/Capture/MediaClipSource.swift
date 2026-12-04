@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Plays local intro/outro bumpers or pre-recorded video clips and vends live BGRA frames
/// to the Metal compositor.
public final class MediaClipSource: @unchecked Sendable {
    private let lock = NSLock()
    private var player: AVPlayer?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var loopObserver: NSObjectProtocol?
    private var shouldLoop = false

    public init() {}

    deinit {
        stop()
    }

    public func play(url: URL, loop: Bool = false) {
        stop()

        let item = AVPlayerItem(url: url)
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: outputSettings)
        item.add(output)

        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.actionAtItemEnd = loop ? .none : .pause

        var observer: NSObjectProtocol?
        if loop {
            observer = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: nil
            ) { [weak newPlayer] _ in
                newPlayer?.seek(to: .zero)
                newPlayer?.play()
            }
        }

        lock.withLock {
            player = newPlayer
            videoOutput = output
            loopObserver = observer
            shouldLoop = loop
        }

        newPlayer.play()
    }

    public func copyCurrentPixelBuffer() -> CVPixelBuffer? {
        let (activePlayer, output) = lock.withLock { (player, videoOutput) }
        guard let activePlayer, let output else { return nil }
        let time = activePlayer.currentTime()
        guard output.hasNewPixelBuffer(forItemTime: time) || time.seconds >= 0 else {
            return nil
        }
        return output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
    }

    public func stop() {
        let (activePlayer, observer) = lock.withLock { () -> (AVPlayer?, NSObjectProtocol?) in
            let p = player
            let o = loopObserver
            player = nil
            videoOutput = nil
            loopObserver = nil
            return (p, o)
        }
        activePlayer?.pause()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
