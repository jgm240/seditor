import AVFoundation

/// Synthesised drumroll sounds (no audio files needed).
final class DrumAudio {
    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var next = 0
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private var started = false

    init() {
        for _ in 0..<6 { let p = AVAudioPlayerNode(); engine.attach(p); engine.connect(p, to: engine.mainMixerNode, format: format); players.append(p) }
    }

    private func start() {
        guard !started else { return }
        started = true
        try? engine.start()
        players.forEach { $0.play() }
    }

    private func play(_ samples: [Float]) {
        start()
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let p = players[next % players.count]; next += 1
        p.scheduleBuffer(buf, at: nil, options: .interrupts)
    }

    private func noise(_ n: Int, decay: Double, tone: Double) -> [Float] {
        var out = [Float](repeating: 0, count: n); var last: Float = 0
        for i in 0..<n {
            let r = Float.random(in: -1...1)
            let hp = r - last * Float(tone); last = r          // crude high-pass → snare-ish
            out[i] = hp * Float(exp(-decay * Double(i) / 44100))
        }
        return out
    }

    /// Snare roll that speeds up and gets louder.
    func roll(seconds: Double) {
        let total = Int(seconds * 44100) + 4000
        var mix = [Float](repeating: 0, count: total)
        var t = 0.0, step = 0.11
        while t < seconds {
            let burst = noise(Int(0.09 * 44100), decay: 40, tone: 0.55)
            let gain = Float(0.18 + 0.55 * (t / seconds)); let start = Int(t * 44100)
            for (i, v) in burst.enumerated() where start + i < total { mix[start + i] += v * gain }
            t += step; step = max(0.028, step * 0.955)
        }
        play(mix)
    }

    func boom(big: Bool) {
        let n = Int((big ? 1.1 : 0.6) * 44100)
        var out = [Float](repeating: 0, count: n)
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / 44100
            let f = max(45, (big ? 140 : 190) * exp(-6 * t)); phase += 2 * .pi * f / 44100
            out[i] = Float(sin(phase) * exp(-5 * t) * (big ? 0.9 : 0.6))
        }
        let crash = noise(n, decay: big ? 5 : 14, tone: 0.3)
        for i in 0..<n { out[i] += crash[i] * (big ? 0.4 : 0.22) }
        play(out)
    }

    func fanfare() {
        let notes: [Double] = [523, 659, 784, 1047]
        let n = Int(1.6 * 44100); var out = [Float](repeating: 0, count: n)
        for (k, f) in notes.enumerated() {
            let start = Int(Double(k) * 0.13 * 44100)
            for i in 0..<(n - start) {
                let t = Double(i) / 44100
                let tri = 2 / Double.pi * asin(sin(2 * .pi * f * t))
                out[start + i] += Float(tri * exp(-3.5 * t) * 0.3)
            }
        }
        play(out)
    }
}
