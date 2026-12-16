@preconcurrency import AVFoundation
import CoreAudio
import OSLog

/// What the Mac plays (the others in a call, whatever app they come from), as 16 kHz mono Float32: a Core Audio process tap on
/// every process, read through a private aggregate device that holds only the tap, as Otai's `hear` does (`capture/tap.rs`).
///
/// Not ScreenCaptureKit: that needs Screen Recording and shows the recording indicator. The tap needs "System Audio Recording"
/// (macOS asks once, from NSAudioCaptureUsageDescription); when it is refused the tap gives exact silence, not an error.
/// macOS 14.2 and later.
@available(macOS 14.2, *)
final class SystemAudio: @unchecked Sendable {
    enum Failure: LocalizedError {
        case tap(OSStatus)
        case device(OSStatus)
        case format
        var errorDescription: String? {
            switch self {
            case .tap(let status): String(localized: "The Mac's sound could not be tapped (\(status)).")
            case .device(let status): String(localized: "The Mac's sound could not be read (\(status)).")
            case .format: String(localized: "The Mac's sound comes in a format Undertone does not read.")
            }
        }
    }

    /// Called on Core Audio's thread with each piece of 16 kHz mono audio.
    var onChunk: (@Sendable ([Float]) -> Void)?

    private let log = Logger(subsystem: "Undertone", category: "system-audio")
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "Undertone.system-audio", qos: .userInitiated)
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    func start() throws {
        stop()
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else { throw Failure.tap(status) }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        status = AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format)
        guard status == noErr, let source = AVAudioFormat(streamDescription: &format),
              source.commonFormat == .pcmFormatFloat32,
              let converter = AVAudioConverter(from: source, to: target)
        else {
            stop()
            throw Failure.format
        }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Undertone · Mac sound",
            kAudioAggregateDeviceUIDKey: "Undertone-tap-\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true],
            ],
        ]
        status = AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device)
        guard status == noErr else {
            stop()
            throw Failure.device(status)
        }

        let target = self.target
        status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, _, _ in
            guard let self,
                  let buffer = AVAudioPCMBuffer(pcmFormat: source, bufferListNoCopy: input, deallocator: nil),
                  buffer.frameLength > 0
            else { return }
            self.convert(buffer, converter: converter, target: target)
        }
        guard status == noErr else {
            stop()
            throw Failure.device(status)
        }
        status = AudioDeviceStart(device, proc)
        guard status == noErr else {
            stop()
            throw Failure.device(status)
        }
        log.info("Tapping the Mac's sound: \(source.sampleRate, format: .fixed(precision: 0)) Hz, \(source.channelCount) channel(s)")
    }

    func stop() {
        if let proc, device != kAudioObjectUnknown {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        proc = nil
        if device != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(device)
            device = AudioObjectID(kAudioObjectUnknown)
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit { stop() }

    private func convert(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, target: AVAudioFormat) {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = out.floatChannelData, out.frameLength > 0 else { return }
        onChunk?(Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength))))
    }
}
