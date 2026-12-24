@preconcurrency import AVFoundation
import CoreAudio
import OSLog
import UndertoneCore

/// A microphone, as 16 kHz mono Float32, only while a dictation is open: the device is opened at each start, so a microphone
/// changed in between is the one used, and macOS's microphone indicator is on only while the owner speaks.
///
/// Read straight from Core Audio, not with AVAudioEngine: after a microphone that would not start, asking the engine for its
/// input never came back (macOS 27), and kept a processor core busy until the app was quit.
///
/// Starting can take a second or more (an iPhone through Continuity has to connect), so it never runs on the main thread, and each
/// start is a `Take` with a queue of its own: one that Core Audio never answers cannot hold up the next. The pill opens at once
/// while the microphone comes up. `onLive` says when the first sound arrives, so the pill can show the moment it really listens.
final class Recorder: @unchecked Sendable {
    enum Failure: LocalizedError {
        case noInput
        case noSound
        var errorDescription: String? {
            switch self {
            case .noInput: String(localized: "No microphone is available.")
            case .noSound: String(localized: "The microphone is not answering.")
            }
        }
    }

    /// Called on the audio thread with the level of each buffer, 0...1.
    var onLevel: (@Sendable (Float) -> Void)?
    /// Called on the audio thread with the first buffer after each start: the microphone is live.
    var onLive: (@Sendable () -> Void)?
    /// Called on the audio thread with each piece of 16 kHz mono audio, for the Notetaker, which reads as it goes.
    var onChunk: (@Sendable ([Float]) -> Void)?
    /// Whether `stop` hands back everything heard. A note keeps nothing here: an hour would be 230 MB.
    let keepsSamples: Bool

    /// How long a microphone has to give its first sound, an iPhone that has to connect included.
    private static let patience: TimeInterval = 8

    private let lock = NSLock()
    private var take: Take?

    init(keepsSamples: Bool = true) {
        self.keepsSamples = keepsSamples
    }

    deinit { take?.close() }

    /// Starts recording from `device`, or from the system's default input when nil. Returns at once; `failed` is called on the
    /// main thread if the microphone cannot start, or gives no sound.
    func start(device: AudioDeviceID? = nil, failed: @escaping @MainActor @Sendable (Error) -> Void) {
        let take = Take(keepsSamples: keepsSamples, onLevel: onLevel, onLive: onLive, onChunk: onChunk)
        swap(take)?.close()
        // Only who closes the take tells of it: nothing is said after `stop`, nor twice.
        let fail: @Sendable (Error) -> Void = { error in
            guard take.close() else { return }
            DispatchQueue.main.async { failed(error) }
        }
        take.open(device, failed: fail)
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.patience) {
            if !take.isLive { fail(Failure.noSound) }
        }
    }

    /// Stops the microphone and hands everything heard since `start` to `done`, on the main thread. Does not wait for the device.
    func stop(_ done: @escaping @MainActor @Sendable ([Float]) -> Void) {
        let take = swap(nil)
        take?.close()
        let samples = take?.samples ?? []
        DispatchQueue.main.async { done(samples) }
    }

    private func swap(_ new: Take?) -> Take? {
        lock.withLock {
            defer { take = new }
            return take
        }
    }
}

/// One recording, from its start to its stop.
private final class Take: @unchecked Sendable {
    private let keepsSamples: Bool
    private let onLevel: (@Sendable (Float) -> Void)?
    private let onLive: (@Sendable () -> Void)?
    private let onChunk: (@Sendable ([Float]) -> Void)?

    private let log = Logger(subsystem: "Undertone", category: "microphone")
    /// Opens and closes the device, in order.
    private let control = DispatchQueue(label: "Undertone.recorder", qos: .userInteractive)
    /// Where Core Audio hands over the sound.
    private let audio = DispatchQueue(label: "Undertone.recorder.audio", qos: .userInteractive)
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    private let lock = NSLock()
    private var heard: [Float] = []
    private var live = false
    private var closed = false
    /// Only touched on `control`.
    private var running: (device: AudioDeviceID, proc: AudioDeviceIOProcID)?

    init(
        keepsSamples: Bool, onLevel: (@Sendable (Float) -> Void)?, onLive: (@Sendable () -> Void)?,
        onChunk: (@Sendable ([Float]) -> Void)?
    ) {
        (self.keepsSamples, self.onLevel, self.onLive, self.onChunk) = (keepsSamples, onLevel, onLive, onChunk)
    }

    var samples: [Float] { lock.withLock { heard } }
    var isLive: Bool { lock.withLock { live } }
    private var isClosed: Bool { lock.withLock { closed } }

    /// The chosen microphone first, then the system's default, then the default again. Only the last failure is told.
    func open(_ device: AudioDeviceID?, failed: @escaping @Sendable (Error) -> Void) {
        control.async { [self] in
            var last: Error = Recorder.Failure.noInput
            for next in device == nil ? [nil, nil] : [device, nil, nil] {
                guard !isClosed else { return }
                do {
                    try start(next)
                    return
                } catch {
                    log.error("Microphone \(next ?? 0) did not start: \(error.localizedDescription, privacy: .public)")
                    last = error
                }
            }
            failed(last)
        }
    }

    /// Nothing is heard from here on; the device is let go of when Core Audio is done with it. False if it was closed already.
    @discardableResult
    func close() -> Bool {
        let first = lock.withLock {
            defer { closed = true }
            return !closed
        }
        guard first else { return false }
        control.async { [self] in
            guard let running else { return }
            AudioDeviceStop(running.device, running.proc)
            AudioDeviceDestroyIOProcID(running.device, running.proc)
            self.running = nil
        }
        return true
    }

    private func start(_ chosen: AudioDeviceID?) throws {
        guard let device = chosen ?? Microphones.defaultInput(), let source = Microphones.format(device),
              let converter = AVAudioConverter(from: source, to: target)
        else { throw Recorder.Failure.noInput }

        var proc: AudioDeviceIOProcID?
        var status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, audio) { [weak self] _, input, _, _, _ in
            // The first stream only: a device with more has a buffer for each.
            guard let self, input.pointee.mNumberBuffers > 0 else { return }
            var first = AudioBufferList(mNumberBuffers: 1, mBuffers: input.pointee.mBuffers)
            withUnsafePointer(to: &first) { list in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: source, bufferListNoCopy: list, deallocator: nil),
                      buffer.frameLength > 0 else { return }
                self.receive(buffer, converter: converter)
            }
        }
        guard status == noErr, let proc else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        status = AudioDeviceStart(device, proc)
        guard status == noErr else {
            AudioDeviceDestroyIOProcID(device, proc)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        running = (device, proc)
    }

    private func receive(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter) {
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
        let first: Bool? = lock.withLock {
            guard !closed else { return nil }
            if keepsSamples { heard.append(contentsOf: chunk) }
            defer { live = true }
            return !live
        }
        guard let first else { return }
        if first { onLive?() }
        onLevel?(Level.meter(chunk))
        onChunk?(Array(chunk))
    }
}

/// Whether the converter's input block has handed over its one buffer.
private final class Fed: @unchecked Sendable {
    var done = false
}
