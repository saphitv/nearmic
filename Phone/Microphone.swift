import AVFAudio
import Foundation

private final class AudioQueue {
    let buffer: OpaquePointer
    init(rate: Double) { buffer = CaptureCreate(rate) }
    deinit { CaptureDestroy(buffer) }
}

final class Microphone {
    private let engine = AVAudioEngine()
    private let session = AVAudioSession.sharedInstance()
    private var audio: AudioQueue?
    private var timer: DispatchSourceTimer?
    private var player: AVAudioPlayerNode?
    private var cueGeneration = 0
    private var feedbackActive = false
    private var packet = [Int16](repeating: 0, count: 480)
    var enabled = false {
        didSet { if let audio { CaptureDiscard(audio.buffer) } }
    }
    var onAudio: (Data) -> Void = { _ in }

    func start() throws {
        let sounds = UserDefaults.standard.bool(forKey: "muteSounds")
        if sounds {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        } else {
            try session.setCategory(.record, mode: .measurement)
        }
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setPreferredSampleRate(48000)
        try session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)
        if let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try session.setPreferredInput(mic)
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32
        else { throw NSError(domain: "NearMic.Audio", code: 1) }
        let audio = AudioQueue(rate: format.sampleRate)
        self.audio = audio
        let sink = AVAudioSinkNode { _, frames, buffers in
            CaptureWrite(audio.buffer, buffers, frames)
            return noErr
        }
        engine.attach(sink)
        engine.connect(input, to: sink, format: format)
        if sounds {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: MuteCue.format)
            player = node
        }
        try engine.start()
        let timer = DispatchSource.makeTimerSource(queue: Transport.queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.enabled && !self.feedbackActive else { CaptureDiscard(audio.buffer); return }
            while CaptureRead(audio.buffer, &self.packet) {
                self.packet.withUnsafeBytes { self.onAudio(Data($0)) }
            }
        }
        self.timer = timer
        timer.resume()
    }

    // All gate changes happen on the same queue as CaptureRead. A rapid
    // second tap supersedes the previous player's completion callback.
    func feedback(muted: Bool) {
        cueGeneration += 1
        let generation = cueGeneration
        if let player, engine.isRunning {
            feedbackActive = true
            player.stop()
            player.scheduleBuffer(muted ? MuteCue.descending : MuteCue.ascending,
                                  completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Transport.queue.asyncAfter(deadline: .now() + 0.035) { [weak self] in
                    self?.finishFeedback(generation)
                }
            }
            player.play()
            // An interrupted output route can drop the completion callback.
            Transport.queue.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.feedbackActive, self.cueGeneration == generation else { return }
                self.player?.stop()
                self.finishFeedback(generation)
            }
        } else if UserDefaults.standard.object(forKey: "muteHaptics") as? Bool != false {
            feedbackActive = true
            Transport.queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.finishFeedback(generation)
            }
        } else {
            finishFeedback(generation)
        }
    }

    private func finishFeedback(_ generation: Int) {
        guard generation == cueGeneration else { return }
        if let audio { CaptureDiscard(audio.buffer) }
        feedbackActive = false
    }

    func stop() {
        cueGeneration += 1
        player?.stop()
        timer?.cancel()
        engine.stop()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
}


extension Microphone {
    static var permission: AVAudioApplication.recordPermission { AVAudioApplication.shared.recordPermission }
    static func requestPermission(_ callback: @escaping (Bool) -> Void) {
        AVAudioApplication.requestRecordPermission(completionHandler: callback)
    }

    static func observe(_ changed: @escaping (Bool?) -> Void) -> [NSObjectProtocol] {
        var observers: [NSObjectProtocol] = []
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
            object: nil, queue: nil) { note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            Transport.queue.async { changed(began) }
        })
        for name in [AVAudioSession.mediaServicesWereResetNotification, .AVAudioEngineConfigurationChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { note in
                let engine = note.object as? AVAudioEngine
                Transport.queue.async {
                    if engine?.isRunning != true { changed(nil) }
                }
            })
        }
        return observers
    }
}
