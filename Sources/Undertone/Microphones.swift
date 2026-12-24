import AVFoundation
import CoreAudio
import Foundation
import IOKit
import Observation
import UndertoneCore

/// The Mac's microphones, from Core Audio. Which one a dictation uses is the owner's list (`MicrophoneOrder`).
enum Microphones {
    struct Input: Equatable {
        var id: AudioDeviceID
        var device: MicrophonePriority.Microphone
        var name: String { device.name }
    }

    /// The microphone the next dictation records from.
    @MainActor static func current() -> Input? { MicrophoneOrder.shared.current() }

    /// Every device with an input stream.
    static func inputs() -> [Input] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasInput(id), let uid = string(id, kAudioDevicePropertyDeviceUID), let name = string(id, kAudioObjectPropertyName)
            else { return nil }
            guard !MicrophonePriority.isPrivate(uid: uid, name: name) else { return nil }
            return Input(id: id, device: .init(uid: uid, name: name, kind: kind(id)))
        }
    }

    private static func kind(_ id: AudioDeviceID) -> MicrophonePriority.Kind {
        switch uint(id, kAudioDevicePropertyTransportType) ?? 0 {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless: .iPhone
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
        case kAudioDeviceTransportTypeUSB: .usb
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: .virtual
        default: .other
        }
    }

    static func defaultInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0
        else { return nil }
        return id
    }

    /// The format the first input stream of `device` hands its sound over in.
    static func format(_ device: AudioDeviceID) -> AVAudioFormat? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain
        )
        var stream = AudioStreamID(0)
        var size = UInt32(MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &stream) == noErr, stream != 0 else { return nil }
        address.mSelector = kAudioStreamPropertyVirtualFormat
        address.mScope = kAudioObjectPropertyScopeGlobal
        var format = AudioStreamBasicDescription()
        size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(stream, &address, 0, nil, &size, &format) == noErr,
              format.mSampleRate > 0, format.mChannelsPerFrame > 0 else { return nil }
        // More than two channels need a layout, or there is no format.
        guard format.mChannelsPerFrame > 2 else { return AVAudioFormat(streamDescription: &format) }
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | format.mChannelsPerFrame)
        return AVAudioFormat(streamDescription: &format, channelLayout: layout)
    }

    /// Whether the Mac's lid is closed (clamshell), from the power management root domain.
    static func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let state = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
        return (state as? Bool) ?? false
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func uint(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}

/// The owner's list of microphones, kept in UserDefaults, and what is connected now. Core Audio says when a device comes or goes;
/// the lid is read at each `refresh`.
@Observable @MainActor
final class MicrophoneOrder {
    static let shared = MicrophoneOrder()

    private(set) var priority = MicrophonePriority()
    private(set) var connected: Set<String> = []
    private(set) var lidClosed = false

    private static let key = "microphones"
    /// Where the one chosen microphone was kept before the list: it goes to the top the first time it is connected.
    private static let chosenKey = "microphoneUID"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let kept = try? JSONDecoder().decode(MicrophonePriority.self, from: data) {
            priority = kept
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { _ = self?.refresh() }
        }
    }

    /// Reads what is connected and takes the newcomers into the list. Returns the inputs, to record from one.
    @discardableResult
    func refresh() -> [Microphones.Input] {
        let inputs = Microphones.inputs()
        let here = Set(inputs.map(\.device.uid))
        let closed = Microphones.lidClosed()
        if here != connected { connected = here }
        if closed != lidClosed { lidClosed = closed }
        // The first list starts with the input selected in macOS, which was used until now.
        let selected = Microphones.defaultInput().flatMap { id in inputs.first { $0.id == id } }?.device
        change { list in
            list.learn(inputs.map(\.device), first: selected.flatMap { closed && $0.kind == .builtIn ? nil : $0.uid })
            if let chosen = UserDefaults.standard.string(forKey: Self.chosenKey), here.contains(chosen) {
                list.move(chosen, to: 0)
                UserDefaults.standard.removeObject(forKey: Self.chosenKey)
            }
        }
        return inputs
    }

    func current() -> Microphones.Input? {
        let inputs = refresh()
        guard let pick = priority.pick(connected: connected, lidClosed: lidClosed) else { return nil }
        return inputs.first { $0.device.uid == pick.uid }
    }

    func move(_ uid: String, to index: Int) { change { $0.move(uid, to: index) } }

    func forget(_ uid: String) { change { $0.forget(uid) } }

    func seen() { change { $0.seen() } }

    private func change(_ edit: (inout MicrophonePriority) -> Void) {
        var list = priority
        edit(&list)
        guard list != priority else { return }
        priority = list
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: Self.key)
    }
}
