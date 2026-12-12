import AVFAudio
import Foundation

@main
struct CueChecks {
    static func main() {
        for (buffer, ascending) in [(MuteCue.ascending, true), (MuteCue.descending, false)] {
            let n = Int(buffer.frameLength)
            let values = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: n)
            precondition(Double(n) / buffer.format.sampleRate == 0.12)
            precondition(values.allSatisfy { $0.isFinite && abs($0) < 0.2 })
            for i in [0, n / 2 - 1, n / 2, n - 1] { precondition(abs(values[i]) < 0.0001) }
            func cycles(_ start: Int) -> Int {
                (start+1 ..< start+n/2).filter { values[$0-1] < 0 && values[$0] >= 0 }.count
            }
            precondition(ascending ? cycles(0) < cycles(n/2) : cycles(0) > cycles(n/2))
        }
        print("PASS  mute and unmute cues, pitch order, fades, duration and headroom")
    }
}
