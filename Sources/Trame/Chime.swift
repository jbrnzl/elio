import AVFoundation
import AppKit

// The opening sound, synthesized on the fly: a warm pad swells, a Dmaj9 arpeggio blooms over it, all in a large hall.
@MainActor
enum Chime {
    private static let engine = AVAudioEngine()
    private static let player = AVAudioPlayerNode()
    private static let reverb = AVAudioUnitReverb()

    static var isAllowed: Bool {
        UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Int != 0
    }

    static func playOpening() {
        guard isAllowed, let buffer = render() else { return }
        if !engine.attachedNodes.contains(player) {
            reverb.loadFactoryPreset(.largeHall2)
            reverb.wetDryMix = 38
            engine.attach(player)
            engine.attach(reverb)
            engine.connect(player, to: reverb, format: buffer.format)
            engine.connect(reverb, to: engine.mainMixerNode, format: buffer.format)
        }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return
        }
        player.scheduleBuffer(buffer)
        player.play()
    }

    static func render() -> AVAudioPCMBuffer? {
        let rate = 44_100.0
        let duration = 4.6
        let frames = AVAudioFrameCount(rate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let left = buffer.floatChannelData?[0], let right = buffer.floatChannelData?[1] else { return nil }
        buffer.frameLength = frames

        // D3, A3, F#4 under everything; D4 A4 E5 F#5 C#6 rising when the planet appears.
        let pad: [Double] = [146.83, 220.0, 369.99]
        let arpeggio: [(start: Double, freq: Double, gain: Double, pan: Double)] = [
            (1.15, 293.66, 0.16, -0.25), (1.27, 440.0, 0.14, 0.2), (1.39, 659.26, 0.12, -0.1),
            (1.51, 739.99, 0.10, 0.3), (1.66, 1108.73, 0.07, -0.3),
        ]

        for i in 0..<Int(frames) {
            let t = Double(i) / rate
            var l = 0.0, r = 0.0

            let swell = t < 1.4 ? pow(sin(.pi / 2 * t / 1.4), 2) : exp(-(t - 1.4) * 1.1)
            for f in pad {
                let tone = sin(2 * .pi * f * t) + 0.18 * sin(2 * .pi * 2 * f * t)
                l += tone * 0.035 * swell * (1 + 0.15 * sin(2 * .pi * 0.7 * t))
                r += (sin(2 * .pi * f * 1.003 * t) + 0.18 * sin(2 * .pi * 2 * f * 1.003 * t)) * 0.035 * swell
            }

            for note in arpeggio where t >= note.start {
                let local = t - note.start
                let envelope = min(local / 0.012, 1) * exp(-local * 1.5)
                // A soft electric-piano body: fundamental, a touch of octave and fifth fading faster; the right side is detuned a hair.
                func body(_ f: Double) -> Double {
                    sin(2 * .pi * f * local)
                        + 0.22 * sin(2 * .pi * 2 * f * local) * exp(-local * 3)
                        + 0.06 * sin(2 * .pi * 3 * f * local) * exp(-local * 5)
                }
                l += body(note.freq) * note.gain * envelope * (1 - note.pan) * 0.7
                r += body(note.freq * 1.002) * note.gain * envelope * (1 + note.pan) * 0.7
            }

            left[i] = Float(tanh(l * 1.2) * 0.8)
            right[i] = Float(tanh(r * 1.2) * 0.8)
        }
        return buffer
    }
}
