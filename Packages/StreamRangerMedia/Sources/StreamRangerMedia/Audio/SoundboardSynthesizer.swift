import AVFoundation
import Foundation
import StreamRangerCore

/// Broadcast-grade stereo DSP synthesizer & audio file loader for the StreamRanger Soundboard.
/// Uses biquad filters, stereo spatial placement, acoustic transient modeling, and multi-tap room
/// reverb with peak normalization so every built-in sound effect sounds crisp and broadcast-ready.
public struct SoundboardSynthesizer: Sendable {
    public static let sampleRate: Double = 48_000

    public init() {}

    public func makeBuffer(for item: SoundEffectItem, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if let filePath = item.filePath, FileManager.default.fileExists(atPath: filePath) {
            return loadAudioFile(url: URL(fileURLWithPath: filePath), targetFormat: format)
        }
        if let synth = item.builtInSynth {
            return synthesize(synth, format: format)
        }
        return nil
    }

    private func loadAudioFile(url: URL, targetFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let frameCount = AVAudioFrameCount(min(file.length, Int64(Self.sampleRate * 30)))
        guard let rawBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frameCount) else {
            return nil
        }
        do {
            try file.read(into: rawBuffer)
        } catch {
            return nil
        }

        if file.processingFormat == targetFormat {
            return rawBuffer
        }

        guard let converter = AVAudioConverter(from: file.processingFormat, to: targetFormat) else {
            return nil
        }
        let ratio = targetFormat.sampleRate / file.processingFormat.sampleRate
        let outFrames = AVAudioFrameCount(Double(rawBuffer.frameLength) * ratio + 64)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outFrames) else {
            return nil
        }
        var consumed = false
        var error: NSError?
        converter.convert(to: outBuffer, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return rawBuffer
        }
        return error == nil ? outBuffer : nil
    }

    public func synthesize(_ kind: BuiltInSoundSynthesis, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        guard sr > 0 else { return nil }
        let (left, right): ([Float], [Float])

        switch kind {
        case .applause:
            (left, right) = renderApplause(sr: sr)
        case .airhorn:
            (left, right) = renderAirhorn(sr: sr)
        case .drumroll:
            (left, right) = renderDrumroll(sr: sr)
        case .ding:
            (left, right) = renderDeskBellDing(sr: sr)
        case .whoosh:
            (left, right) = renderStereoWhoosh(sr: sr)
        case .rimshot:
            (left, right) = renderRimshot(sr: sr)
        case .suspenseHit:
            (left, right) = renderCinemaSuspense(sr: sr)
        case .popChime:
            (left, right) = renderKawaiiPopChime(sr: sr)
        case .taDa:
            (left, right) = renderTaDaFanfare(sr: sr)
        case .sadTrombone:
            (left, right) = renderSadTrombone(sr: sr)
        case .comedyBoing:
            (left, right) = renderComedyBoing(sr: sr)
        case .censorBleep:
            (left, right) = renderCensorBleep(sr: sr)
        case .laughTrack:
            (left, right) = renderLaughTrack(sr: sr)
        case .recordScratch:
            (left, right) = renderRecordScratch(sr: sr)
        }

        let count = min(left.count, right.count)
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channels = buffer.floatChannelData else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(count)

        let (normL, normR) = finalizeMaster(left: left, right: right, sr: sr, targetPeak: 0.82)
        let chCount = Int(format.channelCount)
        for i in 0..<count {
            if chCount >= 2 {
                channels[0][i] = normL[i]
                channels[1][i] = normR[i]
            } else {
                channels[0][i] = 0.5 * (normL[i] + normR[i])
            }
        }
        return buffer
    }

    // MARK: - 1. Realistic Stereo Studio Audience Applause (Individual Hand Claps + Room)

    private func renderApplause(sr: Double) -> ([Float], [Float]) {
        let duration = 2.8
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0xA991_A05E_1234_5678)

        // Simulate 28 distinct audience members clapping asynchronously across the stereo field
        for person in 0..<28 {
            let pan = Float(rng.nextDouble() * 1.8 - 0.9) // -0.9 (L) ... +0.9 (R)
            let gainL = sqrt(max(0, 0.5 * (1.0 - pan)))
            let gainR = sqrt(max(0, 0.5 * (1.0 + pan)))
            let palmFreq = 950.0 + rng.nextDouble() * 1450.0 // unique hand resonance
            let q = 2.0 + rng.nextDouble() * 2.2
            let rate = 3.2 + rng.nextDouble() * 2.4 // claps per second per person
            let personStart = rng.nextDouble() * 0.25
            let personEnd = 1.7 + rng.nextDouble() * 0.75
            let distanceGain = Float(0.35 + rng.nextDouble() * 0.65)

            var t = personStart
            while t < personEnd {
                let startIdx = Int(t * sr)
                let clapDur = Int(0.055 * sr)
                var bp = BiquadFilter.bandpass(freq: palmFreq, q: q, sr: sr)
                var hp = BiquadFilter.highpass(freq: 480.0, q: 0.707, sr: sr)
                let envScale = Float(min(1.0, t / 0.22) * max(0.0, 1.0 - max(0.0, (t - 1.55) / 1.0))) * distanceGain

                for k in 0..<clapDur where (startIdx + k) < n {
                    let kt = Double(k) / sr
                    // Real hand clap has 2-3 rapid micro-slaps within 18ms + fast air decay
                    let micro = exp(-kt * 95.0)
                        + 0.65 * exp(-max(0, kt - 0.009) * 110.0) * (kt >= 0.009 ? 1.0 : 0.0)
                        + 0.35 * exp(-max(0, kt - 0.019) * 80.0) * (kt >= 0.019 ? 1.0 : 0.0)
                    let burst = Float(rng.nextSigned() * micro)
                    let shaped = hp.process(bp.process(burst)) * envScale
                    left[startIdx + k] += shaped * gainL
                    right[startIdx + k] += shaped * gainR
                }
                let jitter = (rng.nextDouble() - 0.5) * 0.055
                t += max(0.11, (1.0 / rate) + jitter)
                _ = person
            }
        }

        // Subtle warm crowd ambience underneath
        var crowdLP = BiquadFilter.bandpass(freq: 1350, q: 0.85, sr: sr)
        for i in 0..<n {
            let t = Double(i) / sr
            let swell = Float(sin(min(1.0, t / 0.35) * .pi * 0.5) * exp(-max(0, t - 1.4) * 1.9))
            let nL = crowdLP.process(Float(rng.nextSigned())) * swell * 0.14
            left[i] += nL
            right[i] += nL * 0.92
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.32, decay: 0.45)
    }

    // MARK: - 2. Real DJ / Hype Triple-Blast Airhorn (BWA-BWA-BWAAAA!)

    private func renderAirhorn(sr: Double) -> ([Float], [Float]) {
        let duration = 1.65
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)

        let blasts: [(start: Double, end: Double)] = [
            (0.00, 0.15),
            (0.20, 0.35),
            (0.41, 1.32)
        ]

        // Classic detuned horn reed cluster (slightly sharp brass chord)
        let baseFreqs: [Double] = [392.0, 493.88, 587.33, 783.99]
        var phases = [[Double]](repeating: [0, 0, 0, 0], count: 2)
        var lpL = BiquadFilter.lowpass(freq: 3400, q: 1.15, sr: sr)
        var lpR = BiquadFilter.lowpass(freq: 3400, q: 1.15, sr: sr)
        var hpL = BiquadFilter.highpass(freq: 320, q: 0.8, sr: sr)
        var hpR = BiquadFilter.highpass(freq: 320, q: 0.8, sr: sr)
        var formantL = BiquadFilter.bandpass(freq: 1480, q: 1.4, sr: sr)
        var formantR = BiquadFilter.bandpass(freq: 1520, q: 1.4, sr: sr)

        for i in 0..<n {
            let t = Double(i) / sr
            var env: Double = 0
            var scoop: Double = 1.0

            for b in blasts {
                if t >= b.start && t <= b.end + 0.04 {
                    let dt = t - b.start
                    let attack = min(1.0, dt / 0.014)
                    let release = t > b.end ? max(0.0, 1.0 - (t - b.end) / 0.04) : 1.0
                    let sustain = b.end - b.start > 0.4 ? max(0.72, 1.0 - dt * 0.25) : 1.0
                    env = max(env, attack * release * sustain)
                    scoop = 0.94 + 0.06 * min(1.0, dt / 0.032) // classic horn attack pitch scoop
                }
            }

            let vibrato = 1.0 + 0.007 * sin(2.0 * .pi * 9.5 * t)
            var sL: Double = 0
            var sR: Double = 0

            for idx in 0..<baseFreqs.count {
                let detuneL = 1.0 - 0.0045 * Double(idx + 1)
                let detuneR = 1.0 + 0.0045 * Double(idx + 1)
                let fL = baseFreqs[idx] * scoop * vibrato * detuneL
                let fR = baseFreqs[idx] * scoop * vibrato * detuneR
                phases[0][idx] = (phases[0][idx] + fL / sr).truncatingRemainder(dividingBy: 1.0)
                phases[1][idx] = (phases[1][idx] + fR / sr).truncatingRemainder(dividingBy: 1.0)
                // Sawtooth + pulse blend for authentic brassy bite
                let sawL = 2.0 * phases[0][idx] - 1.0
                let sawR = 2.0 * phases[1][idx] - 1.0
                let weight = idx == 0 ? 1.0 : (idx == 3 ? 0.55 : 0.78)
                sL += sawL * weight
                sR += sawR * weight
            }

            let drivenL = Float(tanh(sL * 0.85 * env))
            let drivenR = Float(tanh(sR * 0.85 * env))
            let filteredL = hpL.process(lpL.process(drivenL)) + formantL.process(drivenL) * 0.55
            let filteredR = hpR.process(lpR.process(drivenR)) + formantR.process(drivenR) * 0.55
            left[i] = filteredL
            right[i] = filteredR
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.28, decay: 0.42)
    }

    // MARK: - 3. Acoustic Snare Drumroll + Final Crash Hit

    private func renderDrumroll(sr: Double) -> ([Float], [Float]) {
        let duration = 2.15
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0xD200_1101)

        var t = 0.0
        var hand = 0
        while t < 1.52 {
            let norm = t / 1.52
            let vel = Float(0.28 + 0.72 * pow(norm, 1.3))
            let pan: Float = (hand % 2 == 0) ? -0.18 : 0.18
            addAcousticSnare(to: &left, right: &right, at: t, sr: sr, velocity: vel, pan: pan, rng: &rng)
            let interval = max(0.042, 0.088 - norm * 0.044)
            t += interval
            hand += 1
        }

        // Big final snare + crash cymbal climax at 1.55s
        addAcousticSnare(to: &left, right: &right, at: 1.55, sr: sr, velocity: 1.15, pan: 0, rng: &rng)
        addMetallicCymbal(to: &left, right: &right, at: 1.55, duration: 0.58, sr: sr, velocity: 0.9, rng: &rng)

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.24, decay: 0.38)
    }

    // MARK: - 4. Crisp Metallic Studio Desk Bell ("Ding!")

    private func renderDeskBellDing(sr: Double) -> ([Float], [Float]) {
        let duration = 1.6
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0xBE11_0001)

        // Authentic metallic bell mode ratios (fundamental + inharmonic overtones)
        let f0 = 1318.51 // E6 crisp desk bell
        let modes: [(ratio: Double, amp: Double, decay: Double)] = [
            (1.000, 1.00, 2.6),
            (2.000, 0.52, 3.8),
            (2.756, 0.36, 5.2),
            (4.070, 0.22, 7.5),
            (5.404, 0.14, 11.0)
        ]

        var strikeHP = BiquadFilter.highpass(freq: 2200, q: 0.8, sr: sr)
        for i in 0..<n {
            let t = Double(i) / sr
            let attack = min(1.0, t / 0.002)
            var sL = 0.0
            var sR = 0.0
            for (idx, m) in modes.enumerated() {
                let env = exp(-t * m.decay) * attack
                let freqL = f0 * m.ratio
                let freqR = f0 * m.ratio * (1.0 + 0.0009 * Double(idx + 1)) // lush stereo shimmer
                sL += sin(2.0 * .pi * freqL * t) * m.amp * env
                sR += sin(2.0 * .pi * freqR * t) * m.amp * env
            }
            // Crisp metallic striker click in first 12ms
            let clickEnv = Float(exp(-t * 280.0))
            let click = strikeHP.process(Float(rng.nextSigned())) * clickEnv * 0.45
            left[i] = Float(sL) * 0.42 + click
            right[i] = Float(sR) * 0.42 + click
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.22, decay: 0.36)
    }

    // MARK: - 5. Cinematic Stereo Sub-Whoosh (YouTube Scene Transition)

    private func renderStereoWhoosh(sr: Double) -> ([Float], [Float]) {
        let duration = 0.78
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0x0000_5400)

        var z1: Float = 0
        var z2: Float = 0

        for i in 0..<n {
            let t = Double(i) / sr
            let norm = t / duration
            // Asymmetric swell peaking around 45%
            let bell = pow(sin(norm * .pi), 1.35)
            // Sweeping bandpass resonance (180 Hz -> 2600 Hz -> 220 Hz)
            let cutoff = 180.0 + 2400.0 * pow(sin(norm * .pi), 1.8)
            let f = Float(min(0.42, 2.0 * sin(.pi * cutoff / sr)))
            let q: Float = 0.55

            let raw = Float(rng.nextSigned())
            let hp = raw - z1 - q * z2
            z2 += f * hp
            z1 += f * z2
            let air = z2 * Float(bell) * 1.15

            // Deep air-pressure sub thump right at the peak
            let subFreq = 95.0 - 48.0 * norm
            let subEnv = Float(exp(-pow((norm - 0.42) / 0.16, 2.0)))
            let sub = Float(sin(2.0 * .pi * subFreq * t)) * subEnv * 0.55

            // Smooth stereo pan from Left (-0.8) to Right (+0.8)
            let pan = Float((norm * 2.0 - 1.0) * 0.80)
            let gL = sqrt(max(0, 0.5 * (1.0 - pan)))
            let gR = sqrt(max(0, 0.5 * (1.0 + pan)))

            left[i] = air * gL + sub * 0.72
            right[i] = air * gR + sub * 0.72
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.18, decay: 0.25)
    }

    // MARK: - 6. Real 3-Piece Drum Kit Rimshot ("Ba-Dum-Tss!")

    private func renderRimshot(sr: Double) -> ([Float], [Float]) {
        let duration = 1.45
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0xBA00_7551)

        // "Ba" (0.00s): Acoustic snappy snare
        addAcousticSnare(to: &left, right: &right, at: 0.00, sr: sr, velocity: 1.0, pan: -0.12, rng: &rng)
        // "Dum" (0.21s): Warm punchy rack tom with pitch bend
        addAcousticTom(to: &left, right: &right, at: 0.21, sr: sr, startFreq: 165, endFreq: 98, velocity: 1.15, pan: 0.14)
        // "Tss!" (0.46s): Crisp bright splash cymbal shimmer
        addMetallicCymbal(to: &left, right: &right, at: 0.46, duration: 0.92, sr: sr, velocity: 1.0, rng: &rng)

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.26, decay: 0.35)
    }

    // MARK: - 7. Cinema "BRAAAM" Dramatic Suspense Impact

    private func renderCinemaSuspense(sr: Double) -> ([Float], [Float]) {
        let duration = 2.4
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0xC10E_3A00)

        let brassFreqs: [Double] = [73.42, 110.0, 146.83, 220.0] // D2, A2, D3, A3 dark power chord
        var phL = [Double](repeating: 0, count: brassFreqs.count)
        var phR = [Double](repeating: 0, count: brassFreqs.count)
        var lpL = BiquadFilter.lowpass(freq: 920, q: 1.1, sr: sr)
        var lpR = BiquadFilter.lowpass(freq: 920, q: 1.1, sr: sr)

        for i in 0..<n {
            let t = Double(i) / sr
            // Sub-bass boom drop
            let subFreq = 86.0 * exp(-t * 2.4) + 36.7
            let subEnv = exp(-t * 1.45) * min(1.0, t / 0.008)
            let sub = sin(2.0 * .pi * subFreq * t) * subEnv * 0.85

            // Taiko/timpani initial impact thump
            let impactNoise = Float(rng.nextSigned() * exp(-t * 36.0)) * 0.45

            // Rich orchestral brass swell
            let brassEnv = min(1.0, t / 0.08) * exp(-max(0, t - 0.15) * 1.15)
            var bL = 0.0
            var bR = 0.0
            for idx in 0..<brassFreqs.count {
                let fL = brassFreqs[idx] * (1.0 - 0.003 * Double(idx + 1))
                let fR = brassFreqs[idx] * (1.0 + 0.003 * Double(idx + 1))
                phL[idx] = (phL[idx] + fL / sr).truncatingRemainder(dividingBy: 1.0)
                phR[idx] = (phR[idx] + fR / sr).truncatingRemainder(dividingBy: 1.0)
                bL += (2.0 * phL[idx] - 1.0) * (idx < 2 ? 0.85 : 0.45)
                bR += (2.0 * phR[idx] - 1.0) * (idx < 2 ? 0.85 : 0.45)
            }

            let brassL = lpL.process(Float(tanh(bL * 0.9) * brassEnv)) * 0.65
            let brassR = lpR.process(Float(tanh(bR * 0.9) * brassEnv)) * 0.65

            left[i] = Float(sub) + brassL + impactNoise
            right[i] = Float(sub) + brassR + impactNoise
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.36, decay: 0.55)
    }

    // MARK: - 8. Kawaii Bubble Pop + Celesta Sparkle Chime

    private func renderKawaiiPopChime(sr: Double) -> ([Float], [Float]) {
        let duration = 1.05
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)

        // Cute quick bubble pop at 0.00s (upward sine chirp 320Hz -> 960Hz)
        let popFrames = Int(0.065 * sr)
        var popPhase = 0.0
        for i in 0..<min(popFrames, n) {
            let t = Double(i) / sr
            let norm = t / 0.065
            let freq = 320.0 + 680.0 * pow(norm, 0.7)
            popPhase += 2.0 * .pi * freq / sr
            let env = sin(norm * .pi) * exp(-norm * 1.4)
            let s = Float(sin(popPhase) * env * 0.55)
            left[i] += s
            right[i] += s
        }

        // Shimmering Major-9th Celesta Arpeggio (C6 -> E6 -> G6 -> B6)
        let notes: [(start: Double, freq: Double, pan: Float)] = [
            (0.055, 1046.50, -0.35),
            (0.115, 1318.51, -0.10),
            (0.175, 1567.98, 0.15),
            (0.235, 1975.53, 0.38)
        ]

        for note in notes {
            let startIdx = Int(note.start * sr)
            let gL = sqrt(max(0, 0.5 * (1.0 - note.pan)))
            let gR = sqrt(max(0, 0.5 * (1.0 + note.pan)))
            for i in startIdx..<n {
                let dt = Double(i - startIdx) / sr
                let attack = min(1.0, dt / 0.004)
                let env = attack * exp(-dt * 5.2)
                let fundamental = sin(2.0 * .pi * note.freq * dt)
                let octave = 0.32 * sin(2.0 * .pi * note.freq * 2.0 * dt) * exp(-dt * 4.5)
                let bell = 0.15 * sin(2.0 * .pi * note.freq * 3.01 * dt) * exp(-dt * 9.0)
                let s = Float((fundamental + octave + bell) * env * 0.36)
                left[i] += s * gL
                right[i] += s * gR
            }
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.28, decay: 0.42)
    }

    // MARK: - 9. Celebratory "Ta-Da!" Broadcast Fanfare

    private func renderTaDaFanfare(sr: Double) -> ([Float], [Float]) {
        let duration = 1.55
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)

        // Short pickup G4 (0.00-0.14s) -> Big bright C Major chord (0.16-1.35s)
        let events: [(start: Double, dur: Double, freq: Double, pan: Float, amp: Double)] = [
            (0.00, 0.14, 392.00, 0.0, 0.65),    // G4 pickup
            (0.00, 0.14, 783.99, 0.0, 0.35),    // G5 pickup sparkle
            (0.16, 1.25, 261.63, -0.25, 0.55),  // C4
            (0.16, 1.25, 329.63, 0.25, 0.50),   // E4
            (0.16, 1.25, 392.00, -0.15, 0.55),  // G4
            (0.16, 1.25, 523.25, 0.15, 0.72),   // C5 lead
            (0.18, 1.20, 1046.50, 0.35, 0.30)   // C6 glockenspiel sparkle
        ]

        for ev in events {
            let startIdx = Int(ev.start * sr)
            let endIdx = min(n, Int((ev.start + ev.dur) * sr))
            let gL = sqrt(max(0, 0.5 * (1.0 - ev.pan)))
            let gR = sqrt(max(0, 0.5 * (1.0 + ev.pan)))

            for i in startIdx..<endIdx {
                let dt = Double(i - startIdx) / sr
                let attack = min(1.0, dt / 0.018)
                let decay = ev.dur < 0.2 ? exp(-dt * 9.0) : exp(-dt * 2.1)
                // Warm brass + marimba harmonic blend
                let h1 = sin(2.0 * .pi * ev.freq * dt)
                let h2 = 0.45 * sin(2.0 * .pi * ev.freq * 2.0 * dt) * exp(-dt * 1.4)
                let h3 = 0.24 * sin(2.0 * .pi * ev.freq * 3.0 * dt) * exp(-dt * 2.2)
                let h4 = 0.12 * sin(2.0 * .pi * ev.freq * 4.0 * dt) * exp(-dt * 3.5)
                let s = Float((h1 + h2 + h3 + h4) * attack * decay * ev.amp * 0.26)
                left[i] += s * gL
                right[i] += s * gR
            }
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.30, decay: 0.45)
    }

    // MARK: - 10. Iconic Descending "Sad Trombone" (Wah-Wah-Wah-Waaaah)

    private func renderSadTrombone(sr: Double) -> ([Float], [Float]) {
        let duration = 2.45
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)

        // Classic chromatic descent: D4 -> C#4 -> C4 -> B3 (with comedic pitch droop & wah vibrato)
        let notes: [(start: Double, end: Double, fStart: Double, fEnd: Double, vibrato: Bool)] = [
            (0.00, 0.40, 293.66, 289.0, false),
            (0.44, 0.84, 277.18, 272.5, false),
            (0.88, 1.28, 261.63, 257.0, false),
            (1.32, 2.32, 246.94, 212.0, true)
        ]

        var phase = 0.0
        var lp = BiquadFilter.lowpass(freq: 1050, q: 2.2, sr: sr)

        for i in 0..<n {
            let t = Double(i) / sr
            var activeEnv = 0.0
            var freq = 246.94
            var wahCutoff = 900.0

            for note in notes {
                if t >= note.start && t <= note.end {
                    let dt = t - note.start
                    let dur = note.end - note.start
                    let norm = dt / dur
                    let attack = min(1.0, dt / 0.035)
                    let release = min(1.0, (note.end - t) / 0.06)
                    activeEnv = attack * release
                    let bend = note.vibrato ? pow(norm, 1.45) : norm
                    freq = note.fStart + (note.fEnd - note.fStart) * bend
                    if note.vibrato {
                        freq *= (1.0 + 0.022 * sin(2.0 * .pi * 5.8 * dt))
                    }
                    // Muted trombone "wah" vowel formant sweep
                    wahCutoff = 520.0 + 780.0 * sin(norm * .pi)
                    break
                }
            }

            if activeEnv > 0.001 {
                phase = (phase + freq / sr).truncatingRemainder(dividingBy: 1.0)
                let saw = 2.0 * phase - 1.0
                let warmTri = sin(2.0 * .pi * phase) * 0.55
                lp.reconfigureLowpass(freq: wahCutoff, q: 2.4, sr: sr)
                let raw = Float(tanh((saw * 0.65 + warmTri) * 1.25) * activeEnv)
                let shaped = lp.process(raw) * 0.72
                left[i] = shaped
                right[i] = shaped * 0.96
            }
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.25, decay: 0.36)
    }

    // MARK: - Acoustic Drum Building Blocks

    private func addAcousticSnare(
        to left: inout [Float],
        right: inout [Float],
        at time: Double,
        sr: Double,
        velocity: Float,
        pan: Float,
        rng: inout PRNG
    ) {
        let startIdx = Int(time * sr)
        let dur = Int(0.22 * sr)
        var wireHP = BiquadFilter.highpass(freq: 1900, q: 0.9, sr: sr)
        var bodyLP = BiquadFilter.lowpass(freq: 620, q: 1.2, sr: sr)
        let gL = sqrt(max(0, 0.5 * (1.0 - pan)))
        let gR = sqrt(max(0, 0.5 * (1.0 + pan)))

        for k in 0..<dur where (startIdx + k) < left.count {
            let kt = Double(k) / sr
            // Snare drum shell body (pitch drops fast 235 -> 165 Hz)
            let bodyFreq = 165.0 + 70.0 * exp(-kt * 42.0)
            let body = bodyLP.process(Float(sin(2.0 * .pi * bodyFreq * kt) * exp(-kt * 24.0))) * 0.75
            // Crisp metallic snare wires
            let wires = wireHP.process(Float(rng.nextSigned() * exp(-kt * 19.0))) * 0.95
            let s = (body + wires) * velocity * 0.52
            left[startIdx + k] += s * gL
            right[startIdx + k] += s * gR
        }
    }

    private func addAcousticTom(
        to left: inout [Float],
        right: inout [Float],
        at time: Double,
        sr: Double,
        startFreq: Double,
        endFreq: Double,
        velocity: Float,
        pan: Float
    ) {
        let startIdx = Int(time * sr)
        let dur = Int(0.36 * sr)
        let gL = sqrt(max(0, 0.5 * (1.0 - pan)))
        let gR = sqrt(max(0, 0.5 * (1.0 + pan)))
        var phase = 0.0

        for k in 0..<dur where (startIdx + k) < left.count {
            let kt = Double(k) / sr
            let freq = endFreq + (startFreq - endFreq) * exp(-kt * 18.0)
            phase += 2.0 * .pi * freq / sr
            let env = exp(-kt * 9.5) * min(1.0, kt / 0.002)
            let tone = sin(phase) + 0.25 * sin(phase * 1.58) * exp(-kt * 22.0)
            let s = Float(tone * env) * velocity * 0.65
            left[startIdx + k] += s * gL
            right[startIdx + k] += s * gR
        }
    }

    private func addMetallicCymbal(
        to left: inout [Float],
        right: inout [Float],
        at time: Double,
        duration: Double,
        sr: Double,
        velocity: Float,
        rng: inout PRNG
    ) {
        let startIdx = Int(time * sr)
        let dur = Int(duration * sr)
        // Classic TR-808 / bronze cymbal inharmonic square-wave cluster + high-passed sizzle
        let metalFreqs: [Double] = [311.0, 466.0, 587.0, 830.0, 1174.0, 1661.0]
        var hpL = BiquadFilter.highpass(freq: 5200, q: 0.75, sr: sr)
        var hpR = BiquadFilter.highpass(freq: 5400, q: 0.75, sr: sr)

        for k in 0..<dur where (startIdx + k) < left.count {
            let kt = Double(k) / sr
            let env = Float(min(1.0, kt / 0.004) * exp(-kt * 3.8))
            var metal: Double = 0
            for f in metalFreqs {
                metal += (sin(2.0 * .pi * f * kt) >= 0 ? 1.0 : -1.0)
            }
            let sizzleL = Float(metal * 0.09 + rng.nextSigned() * 0.75)
            let sizzleR = Float(metal * 0.09 + rng.nextSigned() * 0.75)
            left[startIdx + k] += hpL.process(sizzleL) * env * velocity * 0.45
            right[startIdx + k] += hpR.process(sizzleR) * env * velocity * 0.45
        }
    }

    // MARK: - 11. ตึ่งโป๊ะ! (Thai Variety-Show Comedy Punchline Boing + Splash)

    private func renderComedyBoing(sr: Double) -> ([Float], [Float]) {
        let duration = 1.45
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0xB019_5555_CAFE_0001)

        // Part A (0.00s): Woody "ตึ่ง" hollow temple block / tom pop
        var woodPhase = 0.0
        for i in 0..<min(n, Int(0.24 * sr)) {
            let t = Double(i) / sr
            let freq = 235.0 + 185.0 * exp(-t * 28.0)
            woodPhase += 2.0 * .pi * freq / sr
            let env = Float(min(1.0, t / 0.003) * exp(-t * 18.0))
            let s = Float(sin(woodPhase) + 0.35 * sin(woodPhase * 2.42)) * env * 0.95
            left[i] += s * 0.85
            right[i] += s * 0.95
        }

        // Part B (0.14s): Iconic rubbery jaw-harp / spring "โบ๊ะ / บ๋อยยย!" bounce
        let boingStart = Int(0.14 * sr)
        var springPhase = 0.0
        var boingBP = BiquadFilter.bandpass(freq: 620, q: 2.2, sr: sr)
        for i in boingStart..<n {
            let t = Double(i - boingStart) / sr
            // Pitch climbs rapidly then wobbles dramatically like a cartoon spring
            let baseFreq = 128.0 + 190.0 * (1.0 - exp(-t * 7.5))
            let wobble = 1.0 + 0.34 * sin(2.0 * .pi * 13.5 * t) * exp(-t * 2.2)
            let freq = baseFreq * wobble
            springPhase += 2.0 * .pi * freq / sr

            // Sawtooth-ish jaw harp harmonics
            let harmonic = sin(springPhase) + 0.65 * sin(springPhase * 2.0) + 0.42 * sin(springPhase * 3.0) + 0.25 * sin(springPhase * 4.0)
            let env = Float(min(1.0, t / 0.008) * exp(-t * 2.6))
            let raw = Float(harmonic) * env
            let filtered = boingBP.process(raw) * 1.4 + raw * 0.32
            left[i] += filtered * 0.82
            right[i] += filtered * 0.88
        }

        // Part C (0.15s): Crisp comedy splash cymbal "โป๊ะ!" accent
        let cymStart = Int(0.15 * sr)
        var cymHP = BiquadFilter.highpass(freq: 4800, q: 0.7, sr: sr)
        for i in cymStart..<n {
            let t = Double(i - cymStart) / sr
            let env = Float(min(1.0, t / 0.004) * exp(-t * 4.2))
            let metallic = Float(rng.nextSigned()) * 0.65
                + Float(sin(2.0 * .pi * 3620 * t) * 0.20 + sin(2.0 * .pi * 5380 * t) * 0.15)
            let cym = cymHP.process(metallic) * env * 0.55
            left[i] += cym * 0.92
            right[i] += cym * 0.78
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.22, decay: 0.45)
    }

    // MARK: - 12. ปี๊บเซ็นเซอร์ (Broadcast 1kHz Comedy Censor Bleep)

    private func renderCensorBleep(sr: Double) -> ([Float], [Float]) {
        let duration = 0.68
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)

        let beepStart = 0.02
        let beepEnd = 0.62
        for i in 0..<n {
            let t = Double(i) / sr
            guard t >= beepStart && t <= beepEnd else { continue }
            let localT = t - beepStart
            let remain = beepEnd - t
            let attack = min(1.0, localT / 0.008)
            let release = min(1.0, remain / 0.015)
            let env = Float(attack * release)

            // Classic broadcast 1000 Hz tone with ultra-subtle 3rd harmonic warmth so it sounds TV-authentic
            let tone = Float(sin(2.0 * .pi * 1000.0 * localT) * 0.94 + sin(2.0 * .pi * 3000.0 * localT) * 0.06)
            let s = tone * env * 0.85
            left[i] = s
            right[i] = s
        }
        return (left, right)
    }

    // MARK: - 13. ขำฮาลั่น 555 (Stereo Studio Comedy Laugh Track)

    private func renderLaughTrack(sr: Double) -> ([Float], [Float]) {
        let duration = 2.15
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0x5555_1A06_4848_0003)

        // Layer 10 distinct comic chuckling voices with staggered "ha-ha-ha!" formant syllables
        for _ in 0..<10 {
            let pan = Float(rng.nextDouble() * 1.6 - 0.8)
            let panL = sqrt(max(0, 0.5 * (1.0 - pan)))
            let panR = sqrt(max(0, 0.5 * (1.0 + pan)))

            let startSec = 0.02 + rng.nextDouble() * 0.24
            let f0Base = 135.0 + rng.nextDouble() * 165.0 // Mix of deep male & bright female chuckles
            let syllableCount = 5 + Int(rng.nextDouble() * 4)
            let syllableStep = 0.145 + rng.nextDouble() * 0.055
            var f1 = BiquadFilter.bandpass(freq: 700 + rng.nextDouble() * 240, q: 3.4, sr: sr)
            var f2 = BiquadFilter.bandpass(freq: 1350 + rng.nextDouble() * 450, q: 4.0, sr: sr)

            for syl in 0..<syllableCount {
                let sylStart = Int((startSec + Double(syl) * syllableStep) * sr)
                let sylDur = Int((0.115 + rng.nextDouble() * 0.03) * sr)
                let sylPitch = f0Base * (1.08 - Double(syl) * 0.045)
                let sylAmp = Float(1.0 - Double(syl) * 0.08)
                var phase = 0.0

                for k in 0..<sylDur {
                    let idx = sylStart + k
                    guard idx < n else { break }
                    let lt = Double(k) / sr
                    let freq = sylPitch * (1.0 - 0.18 * (lt / (Double(sylDur) / sr)))
                    phase += 2.0 * .pi * freq / sr

                    // Glottal pulse + breathy "h" aspiration at onset
                    let voice = sin(phase) + 0.5 * sin(phase * 2.0) + 0.3 * sin(phase * 3.0) + 0.2 * sin(phase * 4.0)
                    let breath = rng.nextSigned() * (lt < 0.03 ? 0.9 : 0.28)
                    let env = Float(sin(.pi * min(1.0, lt / (Double(sylDur) / sr)))) * sylAmp
                    let src = Float(voice * 0.48 + breath * 0.52) * env
                    let shaped = (f1.process(src) * 1.5 + f2.process(src) * 1.1) * 0.55

                    left[idx] += shaped * panL
                    right[idx] += shaped * panR
                }
            }
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.34, decay: 0.55)
    }

    // MARK: - 14. เอ๊ะ?! Record Scratch + Cartoon Slide Whistle

    private func renderRecordScratch(sr: Double) -> ([Float], [Float]) {
        let duration = 1.15
        let n = Int(sr * duration)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        var rng = PRNG(seed: 0x5C8A_7C40_1234_9999)

        // Part A (0.00s–0.44s): Classic vinyl DJ "wicka-wicka-skrrr!" scratch
        var phase = 0.0
        var bp = BiquadFilter.bandpass(freq: 1450, q: 2.0, sr: sr)
        let scratchEnd = Int(0.44 * sr)
        for i in 0..<min(n, scratchEnd) {
            let t = Double(i) / sr
            let norm = t / 0.44
            // Rapid back-and-forth platter velocity curve
            let velocity = sin(norm * .pi * 3.0) * (1.0 - 0.35 * norm) + 0.35 * sin(norm * .pi * 7.0)
            let speed = abs(velocity)
            let freq = 260.0 + speed * 1150.0
            phase += 2.0 * .pi * freq / sr

            let groove = sin(phase) + 0.5 * sin(phase * 2.13) + 0.35 * sin(phase * 3.7)
            let crackle = rng.nextSigned() * (0.28 + 0.45 * speed)
            let env = Float(min(1.0, t / 0.012) * min(1.0, (0.44 - t) / 0.04))
            let sample = bp.process(Float(groove * 0.55 + crackle * 0.45)) * env * 1.5
            left[i] += sample * 0.92
            right[i] += sample * 0.85
        }

        // Part B (0.46s–1.05s): Comical upward "เอ๊ะ?!" slide whistle
        let whistleStart = Int(0.46 * sr)
        var wPhase = 0.0
        for i in whistleStart..<n {
            let t = Double(i - whistleStart) / sr
            let dur = 0.55
            guard t <= dur else { break }
            let norm = t / dur
            // Rising questioning pitch sweep (440Hz -> 1320Hz)
            let freq = 440.0 * pow(3.0, pow(norm, 1.35))
            wPhase += 2.0 * .pi * freq / sr
            let env = Float(min(1.0, t / 0.02) * min(1.0, (dur - t) / 0.05))
            let breath = Float(rng.nextSigned()) * 0.05
            let s = (Float(sin(wPhase) * 0.88 + sin(wPhase * 2.0) * 0.12) + breath) * env * 0.72
            left[i] += s * 0.85
            right[i] += s * 0.92
        }

        return applyStereoRoomReverb(left: left, right: right, sr: sr, mix: 0.18, decay: 0.4)
    }

    // MARK: - On-Device Custom Thai/English Comedy Voice Pad Generator

    /// Synthesizes a custom funny spoken catchphrase pad locally on macOS using the system voice
    /// (`Kanya` for Thai, system default for English) with pure-Swift pitch-shift & comedy broadcast DSP,
    /// saving a ready-to-play 48kHz stereo WAV file at `outputURL`.
    public static func generateVoicePadWAV(
        phrase: String,
        style: ComedyVoiceStyle,
        outputURL: URL
    ) throws {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "StreamRanger.VoicePad", code: -1, userInfo: [NSLocalizedDescriptionKey: "Please enter a phrase to speak."])
        }

        let tmpAIFF = FileManager.default.temporaryDirectory
            .appendingPathComponent("sr_voicepad_\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: tmpAIFF) }

        let hasThai = trimmed.unicodeScalars.contains { (0x0E00...0x0E7F).contains($0.value) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        var args: [String] = []
        if hasThai {
            args += ["-v", "Kanya"]
        }
        // Adjust speaking rate so pitch-shifted voices still sound snappy & punchy
        let sayRate: String
        switch style {
        case .deepUncle: sayRate = "215"
        case .natural: sayRate = "190"
        case .cartoonHigh: sayRate = "165"
        case .arenaEcho: sayRate = "185"
        }
        args += ["-r", sayRate, "-o", tmpAIFF.path, trimmed]
        proc.arguments = args
        try proc.run()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0, FileManager.default.fileExists(atPath: tmpAIFF.path) else {
            throw NSError(domain: "StreamRanger.VoicePad", code: -2, userInfo: [NSLocalizedDescriptionKey: "macOS speech synthesis failed."])
        }

        let inFile = try AVAudioFile(forReading: tmpAIFF)
        let inFormat = inFile.processingFormat
        let inFrames = AVAudioFrameCount(max(1, inFile.length))
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: inFrames) else {
            throw NSError(domain: "StreamRanger.VoicePad", code: -3, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate audio buffer."])
        }
        try inFile.read(into: inBuf)

        guard let inChannels = inBuf.floatChannelData else {
            throw NSError(domain: "StreamRanger.VoicePad", code: -4, userInfo: [NSLocalizedDescriptionKey: "Invalid PCM data."])
        }
        let rawCount = Int(inBuf.frameLength)
        var mono = [Float](repeating: 0, count: rawCount)
        let chCount = Int(inFormat.channelCount)
        for i in 0..<rawCount {
            var sum: Float = 0
            for c in 0..<chCount { sum += inChannels[c][i] }
            mono[i] = sum / Float(max(1, chCount))
        }

        // Trim leading/trailing silence so pads fire with instant zero-lag punch
        let thresh: Float = 0.008
        let firstNonSilent = mono.firstIndex(where: { abs($0) > thresh }) ?? 0
        let lastNonSilent = mono.lastIndex(where: { abs($0) > thresh }) ?? max(0, rawCount - 1)
        let trimmedMono: [Float]
        if lastNonSilent > firstNonSilent {
            let start = max(0, firstNonSilent - Int(inFormat.sampleRate * 0.015))
            let end = min(rawCount - 1, lastNonSilent + Int(inFormat.sampleRate * 0.05))
            trimmedMono = Array(mono[start...end])
        } else {
            trimmedMono = mono
        }

        // Pitch-shift + resample to 48kHz via linear interpolation
        let outSR: Double = 48_000
        let pitchFactor: Double
        switch style {
        case .deepUncle: pitchFactor = 0.72
        case .natural: pitchFactor = 1.0
        case .cartoonHigh: pitchFactor = 1.36
        case .arenaEcho: pitchFactor = 0.86
        }

        let step = (inFormat.sampleRate / outSR) * pitchFactor
        let tailExtra = style == .arenaEcho ? Int(outSR * 0.75) : Int(outSR * 0.14)
        let baseOutCount = max(1, Int(Double(trimmedMono.count) / max(0.1, step)))
        let totalOutCount = baseOutCount + tailExtra

        var left = [Float](repeating: 0, count: totalOutCount)
        var right = [Float](repeating: 0, count: totalOutCount)

        var hp = BiquadFilter.highpass(freq: style == .deepUncle ? 65 : 90, q: 0.7, sr: outSR)
        var lp = BiquadFilter.lowpass(freq: style == .deepUncle ? 5200 : 9500, q: 0.75, sr: outSR)

        for i in 0..<baseOutCount {
            let srcPos = Double(i) * step
            let i0 = min(trimmedMono.count - 1, Int(srcPos))
            let i1 = min(trimmedMono.count - 1, i0 + 1)
            let frac = Float(srcPos - Double(i0))
            let sample = trimmedMono[i0] * (1.0 - frac) + trimmedMono[i1] * frac
            // Gentle broadcast punch saturation
            let shaped = lp.process(hp.process(sample))
            let punched = tanh(shaped * (style == .deepUncle ? 2.1 : 1.45))
            left[i] = punched
            right[i] = punched
        }

        // Add stadium echo or subtle studio room ambiance
        let synth = SoundboardSynthesizer()
        if style == .arenaEcho {
            let echoDelay = Int(0.21 * outSR)
            for i in echoDelay..<totalOutCount {
                left[i] += left[i - echoDelay] * 0.42
                right[i] += right[i - echoDelay] * 0.36
            }
            (left, right) = synth.applyStereoRoomReverb(left: left, right: right, sr: outSR, mix: 0.42, decay: 0.75)
        } else {
            (left, right) = synth.applyStereoRoomReverb(left: left, right: right, sr: outSR, mix: 0.14, decay: 0.35)
        }

        let (normL, normR) = synth.finalizeMaster(left: left, right: right, sr: outSR, targetPeak: 0.86)

        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let outFormat = AVAudioFormat(standardFormatWithSampleRate: outSR, channels: 2),
              let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(normL.count)),
              let outCh = outBuf.floatChannelData else {
            throw NSError(domain: "StreamRanger.VoicePad", code: -5, userInfo: [NSLocalizedDescriptionKey: "Failed to build output WAV buffer."])
        }
        outBuf.frameLength = AVAudioFrameCount(normL.count)
        for i in 0..<normL.count {
            outCh[0][i] = normL[i]
            outCh[1][i] = normR[i]
        }

        let wavSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: outSR,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let outFile = try AVAudioFile(forWriting: outputURL, settings: wavSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try outFile.write(from: outBuf)
    }

    // MARK: - Stereo Multi-Tap Room Reverb & Broadcast Normalization

    private func applyStereoRoomReverb(
        left: [Float],
        right: [Float],
        sr: Double,
        mix: Float,
        decay: Float
    ) -> ([Float], [Float]) {
        let n = left.count
        var outL = left
        var outR = right

        // Early + diffuse stereo reflections (prime-spaced millisecond taps)
        let tapsL: [(ms: Double, gain: Float)] = [
            (19.3, 0.42), (37.1, 0.32), (61.7, 0.24), (89.9, 0.17), (127.3, 0.12), (173.1, 0.08)
        ]
        let tapsR: [(ms: Double, gain: Float)] = [
            (23.7, 0.42), (43.3, 0.31), (71.1, 0.23), (101.5, 0.16), (139.7, 0.11), (191.3, 0.07)
        ]

        for tap in tapsL {
            let d = Int(tap.ms * 0.001 * sr)
            let g = tap.gain * mix * decay
            if d < n {
                for i in d..<n {
                    outL[i] += (left[i - d] * 0.7 + right[i - d] * 0.3) * g
                }
            }
        }
        for tap in tapsR {
            let d = Int(tap.ms * 0.001 * sr)
            let g = tap.gain * mix * decay
            if d < n {
                for i in d..<n {
                    outR[i] += (right[i - d] * 0.7 + left[i - d] * 0.3) * g
                }
            }
        }
        return (outL, outR)
    }

    private func finalizeMaster(left: [Float], right: [Float], sr: Double, targetPeak: Float) -> ([Float], [Float]) {
        let n = min(left.count, right.count)
        var peak: Float = 0.0001
        for i in 0..<n {
            peak = max(peak, abs(left[i]), abs(right[i]))
        }
        let scale = targetPeak / peak
        let fadeSamples = min(n / 8, Int(0.006 * sr))

        var outL = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var env: Float = 1.0
            if i < fadeSamples {
                env = Float(i) / Float(max(1, fadeSamples))
            } else if i > n - fadeSamples {
                env = Float(n - i) / Float(max(1, fadeSamples))
            }
            outL[i] = tanh(left[i] * scale) * env
            outR[i] = tanh(right[i] * scale) * env
        }
        return (outL, outR)
    }
}

// MARK: - Lightweight DSP Helpers (Biquad & Deterministic PRNG)

private struct PRNG {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x1234_5678_9ABC_DEF0 : seed
    }

    mutating func nextDouble() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double((state >> 11) & 0x1F_FFFF_FFFF_FFFF) / Double(0x20_0000_0000_0000)
    }

    mutating func nextSigned() -> Double {
        nextDouble() * 2.0 - 1.0
    }
}

private struct BiquadFilter {
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0
    private var a1: Float = 0, a2: Float = 0
    private var x1: Float = 0, x2: Float = 0
    private var y1: Float = 0, y2: Float = 0

    static func lowpass(freq: Double, q: Double, sr: Double) -> BiquadFilter {
        var f = BiquadFilter()
        f.reconfigureLowpass(freq: freq, q: q, sr: sr)
        return f
    }

    static func highpass(freq: Double, q: Double, sr: Double) -> BiquadFilter {
        let clamped = max(20, min(sr * 0.45, freq))
        let w0 = 2.0 * .pi * clamped / sr
        let alpha = sin(w0) / (2.0 * max(0.1, q))
        let cosW = cos(w0)
        let a0 = 1.0 + alpha
        var f = BiquadFilter()
        f.b0 = Float(((1.0 + cosW) / 2.0) / a0)
        f.b1 = Float((-(1.0 + cosW)) / a0)
        f.b2 = Float(((1.0 + cosW) / 2.0) / a0)
        f.a1 = Float((-2.0 * cosW) / a0)
        f.a2 = Float((1.0 - alpha) / a0)
        return f
    }

    static func bandpass(freq: Double, q: Double, sr: Double) -> BiquadFilter {
        let clamped = max(20, min(sr * 0.45, freq))
        let w0 = 2.0 * .pi * clamped / sr
        let alpha = sin(w0) / (2.0 * max(0.1, q))
        let cosW = cos(w0)
        let a0 = 1.0 + alpha
        var f = BiquadFilter()
        f.b0 = Float(alpha / a0)
        f.b1 = 0
        f.b2 = Float(-alpha / a0)
        f.a1 = Float((-2.0 * cosW) / a0)
        f.a2 = Float((1.0 - alpha) / a0)
        return f
    }

    mutating func reconfigureLowpass(freq: Double, q: Double, sr: Double) {
        let clamped = max(20, min(sr * 0.45, freq))
        let w0 = 2.0 * .pi * clamped / sr
        let alpha = sin(w0) / (2.0 * max(0.1, q))
        let cosW = cos(w0)
        let a0 = 1.0 + alpha
        b0 = Float(((1.0 - cosW) / 2.0) / a0)
        b1 = Float((1.0 - cosW) / a0)
        b2 = Float(((1.0 - cosW) / 2.0) / a0)
        a1 = Float((-2.0 * cosW) / a0)
        a2 = Float((1.0 - alpha) / a0)
    }

    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = x
        y2 = y1
        y1 = y
        return y
    }
}
