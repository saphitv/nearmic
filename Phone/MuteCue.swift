import AVFAudio
import Foundation

// Two short, softly enveloped tones. Render once, outside the capture callback.
enum MuteCue {
    static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    static let descending = make([880, 587.33])
    static let ascending = make([587.33, 880])

    private static func make(_ pitches: [Double]) -> AVAudioPCMBuffer {
        let frames = 2_880
        let length = AVAudioFrameCount(pitches.count * frames)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length)!
        buffer.frameLength = length
        let samples = buffer.floatChannelData![0]
        for (index, hz) in pitches.enumerated() {
            for offset in 0..<frames {
                let t = Double(offset) / format.sampleRate
                let ramp = sin(.pi * Double(offset) / Double(frames - 1))
                let phase = 2 * Double.pi * hz * t
                let tone = sin(phase) + 0.09 * sin(2 * phase)
                samples[index * frames + offset] = Float(0.16 * ramp * ramp * tone)
            }
        }
        return buffer
    }
}
