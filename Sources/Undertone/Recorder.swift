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
        var errorDescription: String? { String(localized: "No microphone is available.") }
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
            // Some microphones will not start in the format the engine hands them (-10868 on macOS 15): the chosen one first,
            // then the system's default, then the default again on a fresh engine. Only the last failure is shown.
            var attempts: [AudioDeviceID?] = device == nil ? [nil, nil] : [device, nil, nil]
            while let next = attempts.first {
                attempts.removeFirst()
                do {
                    try startNow(device: next)
                    return
                } catch {
                    _ = stopNow()
                    if attempts.isEmpty { DispatchQueue.main.async { failed(error) } }
                }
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
        // The system's default needs nothing set: the engine is born on it, in its format.
        if var device, device != Microphones.defaultInput(), let unit = input.audioUnit {
            let status = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr { throw Failure.noInput }
            // The unit keeps the format of the device it was born on (Microsoft Teams Audio, say) on the side the engine
            // reads: set it to the new microphone's own rate and channels, or the engine will not start (-10868).
            var hardware = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            if AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size) == noErr,
               hardware.mSampleRate > 0, hardware.mChannelsPerFrame > 0,
               var client = AVAudioFormat(standardFormatWithSampleRate: hardware.mSampleRate,
                                          channels: hardware.mChannelsPerFrame)?.streamDescription.pointee {
                AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, size)
            }
        }
        // The microphone's own format, read from the hardware side: the output side can still hold the previous device's
        // rate after a switch, and a tap in a format the hardware does not have is an exception that ends the app (seen on
        // macOS 15 with a 48 kHz microphone).
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        let target = self.target
        lock.withLock {
            samples = []
            live = false
        }
        // No format is forced on the tap: buffers come in whatever the node gives, and the converter follows them.
        let converters = Converters(target: target)
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let converter = converters.converter(for: buffer.format) else { return }
            self?.receive(buffer, converter: converter, target: target)
        }
        self.engine = engine
        engine.prepare()
        try engine.start()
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

/// The converter to 16 kHz mono for the format the buffers come in; a new one if the format changes. Audio thread only.
private final class Converters: @unchecked Sendable {
    private let target: AVAudioFormat
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?

    init(target: AVAudioFormat) { self.target = target }

    func converter(for format: AVAudioFormat) -> AVAudioConverter? {
        if format != self.format {
            self.format = format
            converter = format.sampleRate > 0 && format.channelCount > 0 ? AVAudioConverter(from: format, to: target) : nil
        }
        return converter
    }
}
