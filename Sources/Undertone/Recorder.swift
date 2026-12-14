@preconcurrency import AVFoundation
import UndertoneCore

/// The default microphone, as 16 kHz mono Float32, only while a dictation is open: the engine is made at each start, so a
/// microphone changed in between is the one used, and macOS's microphone indicator is on only while the owner speaks.
///
/// Starting can take a second or more (an iPhone through Continuity has to connect), so it never runs on the main thread: `start`
/// and `stop` go in order on the recorder's own queue, and the pill opens at once while the microphone comes up. `onLive` says
/// when the first sound arrives, so the pill can show the moment it really listens.
final class Recorder: @unchecked Sendable {
    enum Failure: LocalizedError {
        case noInput
        var errorDescription: String? { "No microphone is available." }
    }

    /// Called on the audio thread with the level of each buffer, 0...1.
    var onLevel: (@Sendable (Float) -> Void)?
    /// Called on the audio thread with the first buffer after each start: the microphone is live.
    var onLive: (@Sendable () -> Void)?
    /// Called on the audio thread with each piece of 16 kHz mono audio, for the Notetaker, which reads as it goes.
    var onChunk: (@Sendable ([Float]) -> Void)?
    /// Whether `stop` hands back everything heard. A note keeps nothing here: an hour would be 230 MB.
    let keepsSamples: Bool

    init(keepsSamples: Bool = true) {
        self.keepsSamples = keepsSamples
    }

    private let queue = DispatchQueue(label: "Undertone.recorder", qos: .userInteractive)
    private let lock = NSLock()
    private var samples: [Float] = []
    private var live = false
    /// Only touched on `queue`.
    private var engine: AVAudioEngine?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    /// Starts recording from `device`, or from the system's default input when nil. Returns at once; `failed` is called on the
    /// main thread if the microphone cannot start.
    func start(device: AudioDeviceID? = nil, failed: @escaping @MainActor @Sendable (Error) -> Void) {
        queue.async { [self] in
            _ = stopNow()
            do {
                try startNow(device: device)
            } catch {
                DispatchQueue.main.async { failed(error) }
            }
        }
    }

    /// Stops the microphone and hands everything heard since `start` to `done`, on the main thread.
    func stop(_ done: @escaping @MainActor @Sendable ([Float]) -> Void) {
        queue.async { [self] in
            let samples = stopNow()
            DispatchQueue.main.async { done(samples) }
        }
    }

    private func startNow(device: AudioDeviceID?) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if var device, let unit = input.audioUnit {
            let status = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr { throw Failure.noInput }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let converter = AVAudioConverter(from: format, to: target)
        else { throw Failure.noInput }
        let target = self.target
        lock.withLock {
            samples = []
            live = false
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.receive(buffer, converter: converter, target: target)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    private func stopNow() -> [Float] {
        guard let engine else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        return lock.withLock {
            defer { samples = [] }
            return samples
        }
    }

    private func receive(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, target: AVAudioFormat) {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        let fed = Fed()
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed.done {
                status.pointee = .noDataNow
                return nil
            }
            fed.done = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = out.floatChannelData, out.frameLength > 0 else { return }
        let chunk = UnsafeBufferPointer(start: data[0], count: Int(out.frameLength))
        let keeps = keepsSamples
        let first = lock.withLock {
            if keeps { samples.append(contentsOf: chunk) }
            defer { live = true }
            return !live
        }
        if first { onLive?() }
        onLevel?(Level.meter(chunk))
        onChunk?(Array(chunk))
    }
}

/// Whether the converter's input block has handed over its one buffer.
private final class Fed: @unchecked Sendable {
    var done = false
}
