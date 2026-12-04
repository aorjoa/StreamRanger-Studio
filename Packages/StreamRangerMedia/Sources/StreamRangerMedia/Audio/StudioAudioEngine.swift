@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import StreamRangerCore

public struct AudioMeterSnapshot: Sendable {
    public var hostMicLevel: Float
    public var soundboardLevel: Float
    public var masterLevel: Float

    public init(hostMicLevel: Float = 0, soundboardLevel: Float = 0, masterLevel: Float = 0) {
        self.hostMicLevel = hostMicLevel
        self.soundboardLevel = soundboardLevel
        self.masterLevel = masterLevel
    }
}

/// Real-time AVAudioEngine studio audio mixer with live Voice FX presets,
/// polyphonic Soundboard with auto-ducking, VU metering, and multi-track PCM taps.
/// All engine graph mutations and AVAudioPlayerNode calls are serialized on `audioControlQueue`
/// to prevent Obj-C NSExceptions on rapid clicks or audio route/sample-rate changes.
public final class StudioAudioEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let audioControlQueue = DispatchQueue(label: "com.streamranger.audio.control", qos: .userInteractive)
    private let synthQueue = DispatchQueue(label: "com.streamranger.audio.synth", qos: .userInitiated)

    private let micInputMixer = AVAudioMixerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: 5)
    private let reverbNode = AVAudioUnitReverb()
    private let delayNode = AVAudioUnitDelay()
    private let distortionNode = AVAudioUnitDistortion()
    private let micGainMixer = AVAudioMixerNode()

    private let soundboardMixer = AVAudioMixerNode()
    private let sfxPlayers: [AVAudioPlayerNode]
    private var nextSFXPlayerIndex = 0
    private var activeSFXCount = 0

    private let masterBus = AVAudioMixerNode()
    private let synthesizer = SoundboardSynthesizer()
    private let meterLock = NSLock()
    private let cacheLock = NSLock()

    private var cachedBuffers: [UUID: AVAudioPCMBuffer] = [:]
    private var sfxFormat: AVAudioFormat
    private var activeVoiceFX: VoiceFXPreset = .clean
    private var isMicMuted = false
    private var micGain: Float = 1.0
    private var sfxMasterVolume: Float = 0.85
    private var monitoringEnabled = true
    private var monitoringVolume: Float = 0.85
    private var autoDuckingEnabled = true
    private var preferMicInput = false
    private var hasMicInput = false
    private var isStarted = false
    private var tapsInstalled = false
    private var configObserver: NSObjectProtocol?
    private var pendingConfigChangeWorkItem: DispatchWorkItem?

    private var meterSnapshot = AudioMeterSnapshot()
    private var masterTapConsumers: [UUID: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void] = [:]
    private var micTapConsumers: [UUID: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void] = [:]
    private var sfxTapConsumers: [UUID: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void] = [:]
    private var meterHandler: (@Sendable (AudioMeterSnapshot) -> Void)?

    public init(polyphony: Int = 12) {
        self.sfxPlayers = (0..<max(4, polyphony)).map { _ in AVAudioPlayerNode() }
        self.sfxFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

        self.configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        }
    }

    deinit {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        stop()
    }

    public func start(enableMicrophone: Bool = true) throws {
        try audioControlQueue.sync {
            preferMicInput = enableMicrophone
            isStarted = true
            try startOnControlQueue(enableMicrophone: enableMicrophone)
        }
    }

    public func stop() {
        audioControlQueue.sync {
            isStarted = false
            pendingConfigChangeWorkItem?.cancel()
            pendingConfigChangeWorkItem = nil
            stopOnControlQueue()
        }
    }

    /// Pre-synthesizes all built-in soundboard pads off the main thread so clicks have zero latency.
    public func prewarmSoundboard(_ items: [SoundEffectItem]) {
        let format = cacheLock.withLock { sfxFormat }
        synthQueue.async { [weak self] in
            guard let self else { return }
            for item in items {
                let alreadyCached = self.cacheLock.withLock { self.cachedBuffers[item.id]?.format == format }
                if !alreadyCached, let buf = self.synthesizer.makeBuffer(for: item, format: format) {
                    self.cacheLock.withLock {
                        if self.sfxFormat == format {
                            self.cachedBuffers[item.id] = buf
                        }
                    }
                }
            }
        }
    }

    public func setMeterHandler(_ handler: (@Sendable (AudioMeterSnapshot) -> Void)?) {
        meterLock.withLock { meterHandler = handler }
    }

    @discardableResult
    public func addMasterTapConsumer(_ handler: @escaping @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void) -> UUID {
        let id = UUID()
        meterLock.withLock { masterTapConsumers[id] = handler }
        return id
    }

    public func removeMasterTapConsumer(_ id: UUID) {
        _ = meterLock.withLock { masterTapConsumers.removeValue(forKey: id) }
    }

    @discardableResult
    public func addMicTapConsumer(_ handler: @escaping @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void) -> UUID {
        let id = UUID()
        meterLock.withLock { micTapConsumers[id] = handler }
        return id
    }

    public func removeMicTapConsumer(_ id: UUID) {
        _ = meterLock.withLock { micTapConsumers.removeValue(forKey: id) }
    }

    @discardableResult
    public func addSoundboardTapConsumer(_ handler: @escaping @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void) -> UUID {
        let id = UUID()
        meterLock.withLock { sfxTapConsumers[id] = handler }
        return id
    }

    public func removeSoundboardTapConsumer(_ id: UUID) {
        _ = meterLock.withLock { sfxTapConsumers.removeValue(forKey: id) }
    }

    public func setMicMuted(_ muted: Bool) {
        audioControlQueue.async { [weak self] in
            guard let self else { return }
            self.isMicMuted = muted
            self.updateMicOutputVolumeOnControlQueue()
        }
    }

    public func setMicGain(_ gain: Float) {
        let clamped = max(0, min(2.0, gain))
        audioControlQueue.async { [weak self] in
            guard let self else { return }
            self.micGain = clamped
            self.updateMicOutputVolumeOnControlQueue()
        }
    }

    public func setSoundboardVolume(_ volume: Float) {
        let clamped = max(0, min(1.5, volume))
        audioControlQueue.async { [weak self] in
            guard let self else { return }
            self.sfxMasterVolume = clamped
            self.soundboardMixer.outputVolume = clamped
        }
    }

    public func setAutoDucking(_ enabled: Bool) {
        audioControlQueue.async { [weak self] in
            guard let self else { return }
            self.autoDuckingEnabled = enabled
            self.updateMicOutputVolumeOnControlQueue()
        }
    }

    public func setMonitoringEnabled(_ enabled: Bool) {
        audioControlQueue.async { [weak self] in
            guard let self else { return }
            self.monitoringEnabled = enabled
            self.engine.mainMixerNode.outputVolume = enabled ? self.monitoringVolume : 0.0
        }
    }

    public func setMonitoringVolume(_ volume: Float) {
        let clamped = max(0, min(1.0, volume))
        audioControlQueue.async { [weak self] in
            guard let self else { return }
            self.monitoringVolume = clamped
            self.engine.mainMixerNode.outputVolume = self.monitoringEnabled ? clamped : 0.0
        }
    }

    public func applyVoiceFX(_ preset: VoiceFXPreset) {
        audioControlQueue.async { [weak self] in
            self?.applyVoiceFXOnControlQueue(preset)
        }
    }

    /// Immediately silences all active soundboard voices and restores mic ducking.
    public func stopAllSoundEffects() {
        audioControlQueue.async { [weak self] in
            guard let self else { return }
            for player in self.sfxPlayers {
                if player.engine === self.engine && player.isPlaying {
                    player.stop()
                }
            }
            self.activeSFXCount = 0
            self.updateMicOutputVolumeOnControlQueue()
        }
    }

    /// Triggers a soundboard cue safely off the main thread with full format and engine-state guards.
    public func triggerSoundEffect(_ item: SoundEffectItem) {
        let currentFormat = cacheLock.withLock { sfxFormat }
        let cached = cacheLock.withLock { () -> AVAudioPCMBuffer? in
            guard let existing = cachedBuffers[item.id], existing.format == currentFormat else { return nil }
            return existing
        }

        if let cached {
            scheduleBufferSafely(cached, item: item)
        } else {
            // Synthesize off the main thread so UI never stalls and audio taps never block
            synthQueue.async { [weak self] in
                guard let self else { return }
                let targetFmt = self.cacheLock.withLock { self.sfxFormat }
                guard let created = self.synthesizer.makeBuffer(for: item, format: targetFmt) else { return }
                self.cacheLock.withLock {
                    if self.sfxFormat == targetFmt {
                        self.cachedBuffers[item.id] = created
                    }
                }
                self.scheduleBufferSafely(created, item: item)
            }
        }
    }

    public var masterAudioFormat: AVAudioFormat {
        cacheLock.withLock { sfxFormat }
    }

    // MARK: - Private Control-Queue Operations

    private func scheduleBufferSafely(_ buffer: AVAudioPCMBuffer, item: SoundEffectItem) {
        audioControlQueue.async { [weak self] in
            guard let self else { return }

            if !self.engine.isRunning {
                do {
                    try self.startOnControlQueue(enableMicrophone: self.preferMicInput)
                } catch {
                    // Fallback to soundboard-only mode if mic hardware changed
                    try? self.startOnControlQueue(enableMicrophone: false)
                }
            }

            guard self.engine.isRunning else { return }

            // Pick an idle voice first to avoid abruptly interrupting an active voice
            let player: AVAudioPlayerNode
            if let idle = self.sfxPlayers.first(where: { $0.engine === self.engine && !$0.isPlaying }) {
                player = idle
            } else {
                let candidate = self.sfxPlayers[self.nextSFXPlayerIndex % self.sfxPlayers.count]
                self.nextSFXPlayerIndex = (self.nextSFXPlayerIndex + 1) % self.sfxPlayers.count
                player = candidate
            }

            guard player.engine === self.engine else { return }

            // Guarantee buffer format matches the player's connected output bus format
            let playerFormat = player.outputFormat(forBus: 0)
            guard playerFormat.sampleRate > 0 && playerFormat.channelCount > 0 else { return }

            let playableBuffer: AVAudioPCMBuffer
            if buffer.format == playerFormat {
                playableBuffer = buffer
            } else {
                guard let regenerated = self.synthesizer.makeBuffer(for: item, format: playerFormat) else {
                    return
                }
                self.cacheLock.withLock {
                    self.sfxFormat = playerFormat
                    self.cachedBuffers[item.id] = regenerated
                }
                playableBuffer = regenerated
            }

            guard playableBuffer.frameLength > 0 else { return }

            let wasPlaying = player.isPlaying
            player.volume = max(0, min(1.5, item.volume))

            self.activeSFXCount += 1
            self.updateMicOutputVolumeOnControlQueue()

            // Use `.interrupts` on an already-playing voice instead of stop()+play() to avoid
            // AVAudioPlayerNodeImpl render-slice races under rapid clicks.
            let scheduleOptions: AVAudioPlayerNodeBufferOptions = wasPlaying ? [.interrupts] : []
            player.scheduleBuffer(playableBuffer, at: nil, options: scheduleOptions) { [weak self] in
                guard let self else { return }
                self.audioControlQueue.async { [weak self] in
                    guard let self else { return }
                    self.activeSFXCount = max(0, self.activeSFXCount - 1)
                    self.updateMicOutputVolumeOnControlQueue()
                }
            }

            if !wasPlaying && self.engine.isRunning && player.engine === self.engine {
                player.play()
            }
        }
    }

    private func updateMicOutputVolumeOnControlQueue() {
        if isMicMuted {
            micGainMixer.outputVolume = 0.0
        } else if autoDuckingEnabled && activeSFXCount > 0 {
            micGainMixer.outputVolume = micGain * 0.45
        } else {
            micGainMixer.outputVolume = micGain
        }
    }

    private func handleConfigurationChange() {
        audioControlQueue.async { [weak self] in
            guard let self else { return }
            self.cacheLock.withLock { self.cachedBuffers.removeAll() }
            self.pendingConfigChangeWorkItem?.cancel()

            guard self.isStarted else { return }

            // Debounce rapid Bluetooth/AirPods route & sample-rate switches so we don't collide
            // with CoreAudio HAL teardown (-10851 / -10877).
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isStarted else { return }
                do {
                    try self.startOnControlQueue(enableMicrophone: self.preferMicInput)
                } catch {
                    try? self.startOnControlQueue(enableMicrophone: false)
                }
            }
            self.pendingConfigChangeWorkItem = work
            self.audioControlQueue.asyncAfter(deadline: .now() + 0.16, execute: work)
        }
    }

    private func startOnControlQueue(enableMicrophone: Bool) throws {
        stopOnControlQueue()

        engine.reset()
        configureGraphOnControlQueue(enableMicInput: enableMicrophone)
        applyVoiceFXOnControlQueue(activeVoiceFX)
        installTapsOnControlQueue()

        engine.prepare()
        try engine.start()
    }

    private func stopOnControlQueue() {
        for player in sfxPlayers {
            if player.engine != nil && player.isPlaying {
                player.stop()
            }
        }
        activeSFXCount = 0

        if tapsInstalled {
            masterBus.removeTap(onBus: 0)
            soundboardMixer.removeTap(onBus: 0)
            if hasMicInput {
                micGainMixer.removeTap(onBus: 0)
            }
            tapsInstalled = false
        }

        if engine.isRunning {
            engine.stop()
        }
    }

    private func applyVoiceFXOnControlQueue(_ preset: VoiceFXPreset) {
        activeVoiceFX = preset

        reverbNode.wetDryMix = 0
        delayNode.wetDryMix = 0
        delayNode.delayTime = 0.25
        delayNode.feedback = 25
        distortionNode.wetDryMix = 0
        distortionNode.preGain = -6

        let sub = eqNode.bands[0]
        let low = eqNode.bands[1]
        let mid = eqNode.bands[2]
        let presence = eqNode.bands[3]
        let high = eqNode.bands[4]

        sub.filterType = .highPass
        sub.frequency = 65
        sub.gain = 0
        sub.bypass = false

        low.filterType = .lowShelf
        low.frequency = 140
        low.gain = 0
        low.bypass = false

        mid.filterType = .parametric
        mid.frequency = 1200
        mid.bandwidth = 1.2
        mid.gain = 0
        mid.bypass = false

        presence.filterType = .parametric
        presence.frequency = 3400
        presence.bandwidth = 1.1
        presence.gain = 0
        presence.bypass = false

        high.filterType = .highShelf
        high.frequency = 7500
        high.gain = 0
        high.bypass = false

        switch preset {
        case .clean:
            sub.frequency = 75
        case .podcastWarmth:
            sub.frequency = 85
            low.frequency = 150
            low.gain = 3.8
            mid.frequency = 420
            mid.bandwidth = 1.0
            mid.gain = -2.2
            presence.frequency = 3600
            presence.gain = 3.2
            high.frequency = 9500
            high.gain = 1.8
            reverbNode.loadFactoryPreset(.smallRoom)
            reverbNode.wetDryMix = 4
        case .radioHost:
            sub.frequency = 240
            low.gain = -3.0
            mid.frequency = 1750
            mid.bandwidth = 1.1
            mid.gain = 5.5
            presence.frequency = 3200
            presence.gain = 3.5
            high.filterType = .lowPass
            high.frequency = 4400
            distortionNode.loadFactoryPreset(.speechRadioTower)
            distortionNode.preGain = -10
            distortionNode.wetDryMix = 9
        case .arenaReverb:
            reverbNode.loadFactoryPreset(.largeHall2)
            reverbNode.wetDryMix = 32
        case .deepVoice:
            sub.frequency = 50
            low.frequency = 165
            low.gain = 8.5
            mid.frequency = 680
            mid.gain = -3.5
            high.filterType = .lowPass
            high.frequency = 4800
            reverbNode.loadFactoryPreset(.mediumRoom)
            reverbNode.wetDryMix = 8
        case .brightChipmunk:
            sub.frequency = 320
            low.gain = -10.0
            mid.frequency = 2100
            mid.gain = 6.0
            presence.frequency = 4600
            presence.gain = 7.0
            high.gain = 6.0
        case .sciFiEcho:
            delayNode.delayTime = 0.21
            delayNode.feedback = 38
            delayNode.wetDryMix = 28
            reverbNode.loadFactoryPreset(.cathedral)
            reverbNode.wetDryMix = 18
        }
    }

    private func configureGraphOnControlQueue(enableMicInput: Bool) {
        let outputHWFormat = engine.outputNode.outputFormat(forBus: 0)
        let sampleRate = outputHWFormat.sampleRate > 0 ? outputHWFormat.sampleRate : 48_000
        let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        cacheLock.withLock {
            if sfxFormat != stereoFormat {
                cachedBuffers.removeAll()
            }
            sfxFormat = stereoFormat
        }

        let nodes: [AVAudioNode] = [
            micInputMixer, eqNode, reverbNode, delayNode, distortionNode,
            micGainMixer, soundboardMixer, masterBus
        ] + sfxPlayers

        for node in nodes {
            if node.engine == nil {
                engine.attach(node)
            } else {
                engine.disconnectNodeInput(node)
                engine.disconnectNodeOutput(node)
            }
        }

        for player in sfxPlayers {
            engine.connect(player, to: soundboardMixer, format: stereoFormat)
        }

        engine.connect(soundboardMixer, to: masterBus, format: stereoFormat)
        soundboardMixer.outputVolume = sfxMasterVolume

        let micAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if enableMicInput && micAuthorized {
            let inputNode = engine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            if inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 {
                engine.connect(inputNode, to: micInputMixer, format: nil)
                engine.connect(micInputMixer, to: eqNode, format: stereoFormat)
                engine.connect(eqNode, to: distortionNode, format: stereoFormat)
                engine.connect(distortionNode, to: delayNode, format: stereoFormat)
                engine.connect(delayNode, to: reverbNode, format: stereoFormat)
                engine.connect(reverbNode, to: micGainMixer, format: stereoFormat)
                engine.connect(micGainMixer, to: masterBus, format: stereoFormat)
                updateMicOutputVolumeOnControlQueue()
                hasMicInput = true
            } else {
                hasMicInput = false
            }
        } else {
            hasMicInput = false
        }

        engine.connect(masterBus, to: engine.mainMixerNode, format: stereoFormat)
        engine.mainMixerNode.outputVolume = monitoringEnabled ? monitoringVolume : 0.0
    }

    private func installTapsOnControlQueue() {
        let tapFormat = cacheLock.withLock { sfxFormat }

        masterBus.installTap(onBus: 0, bufferSize: 1024, format: tapFormat) { [weak self] buffer, time in
            guard let self else { return }
            let rms = Self.computeRMS(buffer)
            let (consumers, handler, snap) = self.meterLock.withLock {
                () -> ([@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void], (@Sendable (AudioMeterSnapshot) -> Void)?, AudioMeterSnapshot) in
                self.meterSnapshot.masterLevel = rms
                return (Array(self.masterTapConsumers.values), self.meterHandler, self.meterSnapshot)
            }
            for consumer in consumers {
                consumer(buffer, time)
            }
            handler?(snap)
        }

        soundboardMixer.installTap(onBus: 0, bufferSize: 1024, format: tapFormat) { [weak self] buffer, time in
            guard let self else { return }
            let rms = Self.computeRMS(buffer)
            let consumers = self.meterLock.withLock { () -> [@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void] in
                self.meterSnapshot.soundboardLevel = rms
                return Array(self.sfxTapConsumers.values)
            }
            for consumer in consumers {
                consumer(buffer, time)
            }
        }

        if hasMicInput {
            micGainMixer.installTap(onBus: 0, bufferSize: 1024, format: tapFormat) { [weak self] buffer, time in
                guard let self else { return }
                let rms = Self.computeRMS(buffer)
                let consumers = self.meterLock.withLock { () -> [@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void] in
                    self.meterSnapshot.hostMicLevel = rms
                    return Array(self.micTapConsumers.values)
                }
                for consumer in consumers {
                    consumer(buffer, time)
                }
            }
        }

        tapsInstalled = true
    }

    private static func computeRMS(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }
        let samples = channelData[0]
        var sum: Float = 0
        for i in 0..<frameLength {
            let s = samples[i]
            sum += s * s
        }
        let rms = sqrt(sum / Float(frameLength))
        return min(1.0, rms * 3.2)
    }
}
