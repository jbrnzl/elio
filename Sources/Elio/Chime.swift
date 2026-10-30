import AVFoundation
import AppKit

// The opening sound, synthesized on the fly. Nothing strikes: every voice fades in, like bowed glass in a cathedral.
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
            reverb.loadFactoryPreset(.cathedral)
            reverb.wetDryMix = 45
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

    private struct Voice {
        let start: Double
        let freq: Double
        let gain: Double
        let attack: Double
        let release: Double
        let pan: Double
    }

    // D2 A2 D3 swell from silence as the light is born; F#5 A5 C#6 E6 light up under the words;
    // D6 and A6 breathe in while the light becomes the window.
    private static let voices: [Voice] = [
        Voice(start: 0.3, freq: 73.42, gain: 0.10, attack: 1.8, release: 3.4, pan: 0),
        Voice(start: 0.3, freq: 110.0, gain: 0.07, attack: 2.0, release: 3.4, pan: -0.2),
        Voice(start: 0.5, freq: 146.83, gain: 0.05, attack: 2.0, release: 3.2, pan: 0.2),
        Voice(start: 1.25, freq: 739.99, gain: 0.030, attack: 0.5, release: 2.2, pan: -0.5),
        Voice(start: 1.55, freq: 880.0, gain: 0.026, attack: 0.5, release: 2.2, pan: 0.45),
        Voice(start: 2.15, freq: 1108.73, gain: 0.022, attack: 0.5, release: 2.0, pan: -0.3),
        Voice(start: 2.45, freq: 1318.51, gain: 0.020, attack: 0.6, release: 2.0, pan: 0.35),
        Voice(start: 4.75, freq: 1174.66, gain: 0.020, attack: 0.8, release: 1.8, pan: 0.1),
        Voice(start: 4.9, freq: 1760.0, gain: 0.010, attack: 0.9, release: 1.6, pan: -0.1),
    ]

    static func render() -> AVAudioPCMBuffer? {
        let rate = 44_100.0
        let duration = 8.0
        let frames = AVAudioFrameCount(rate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let left = buffer.floatChannelData?[0], let right = buffer.floatChannelData?[1] else { return nil }
        buffer.frameLength = frames

        for i in 0..<Int(frames) {
            let t = Double(i) / rate
            var l = 0.0, r = 0.0
            for voice in voices where t >= voice.start {
                let local = t - voice.start
                let rise = min(local / voice.attack, 1)
                let envelope = rise * rise * (3 - 2 * rise) * exp(-max(0, local - voice.attack) / voice.release)
                // A slow shimmer keeps the glass alive; the right side is detuned a hair for width.
                let shimmer = 1 + 0.08 * sin(2 * .pi * (4.2 + voice.freq / 2000) * local)
                let tone = { (f: Double) in sin(2 * .pi * f * local) + 0.12 * sin(2 * .pi * 2 * f * local) }
                l += tone(voice.freq) * voice.gain * envelope * shimmer * (1 - voice.pan)
                r += tone(voice.freq * 1.0015) * voice.gain * envelope * shimmer * (1 + voice.pan)
            }
            let fadeOut = t > duration - 1 ? (duration - t) : 1
            left[i] = Float(l * fadeOut)
            right[i] = Float(r * fadeOut)
        }
        return buffer
    }
}
