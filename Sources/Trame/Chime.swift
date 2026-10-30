import AVFoundation
import AppKit

// The opening sound, synthesized on the fly: an airy swell while the orbit draws, then a soft two-note bell.
@MainActor
enum Chime {
    private static let engine = AVAudioEngine()
    private static let player = AVAudioPlayerNode()

    static var isAllowed: Bool {
        UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Int != 0
    }

    static func playOpening() {
        guard isAllowed, let buffer = render() else { return }
        if engine.attachedNodes.contains(player) == false {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
        }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return
        }
        player.scheduleBuffer(buffer)
        player.play()
    }

    private static func render() -> AVAudioPCMBuffer? {
        let rate = 44_100.0
        let duration = 2.6
        let frames = AVAudioFrameCount(rate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let left = buffer.floatChannelData?[0], let right = buffer.floatChannelData?[1] else { return nil }
        buffer.frameLength = frames

        var generator = SystemRandomNumberGenerator()
        var lowL: Float = 0, lowR: Float = 0
        // Bell partials: E5 then B5, each with a quiet octave shimmer.
        let bells: [(start: Double, freq: Double, gain: Double)] = [
            (0.62, 659.25, 0.20), (0.62, 1318.5, 0.05),
            (0.78, 987.77, 0.16), (0.78, 1975.5, 0.04),
            (0.78, 2637.0, 0.015),
        ]

        for i in 0..<Int(frames) {
            let t = Double(i) / rate

            // Swell: filtered noise that rises over the first second, then breathes out.
            let swellEnvelope = t < 0.9 ? pow(t / 0.9, 2) : exp(-(t - 0.9) * 5)
            let cutoff = Float(0.02 + 0.10 * min(t / 0.9, 1))
            lowL += cutoff * (Float.random(in: -1...1, using: &generator) - lowL)
            lowR += cutoff * (Float.random(in: -1...1, using: &generator) - lowR)
            let swell = Float(swellEnvelope * 0.09)

            var bell = 0.0
            for partial in bells where t >= partial.start {
                let local = t - partial.start
                let attack = min(local / 0.006, 1)
                bell += sin(2 * .pi * partial.freq * local) * partial.gain * attack * exp(-local * 2.4)
            }

            left[i] = lowL * swell + Float(bell)
            right[i] = lowR * swell + Float(bell * 0.96)
        }
        return buffer
    }
}
