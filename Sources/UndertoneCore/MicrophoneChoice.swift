import Foundation

/// Which microphone a dictation uses. Pure: the devices and the Mac's state come in.
///
/// macOS keeps the built-in microphone as the default input when the lid is closed (clamshell), and it then hears nothing: a
/// dictation would be silent. So, unless the owner chose one:
/// 1. the system's default input, unless it is the built-in microphone with the lid closed;
/// 2. else the first real input that is not built in (an iPhone through Continuity, a USB or Bluetooth microphone), not a virtual
///    one (Teams, Zoom, loopback drivers);
/// 3. else the default: a virtual input (Teams Audio) is never picked on its own, as it carries no voice.
public enum MicrophoneChoice {
    public struct Device: Equatable, Sendable {
        public var uid: String
        public var name: String
        public var builtIn: Bool
        public var virtual: Bool

        public init(uid: String, name: String, builtIn: Bool, virtual: Bool) {
            self.uid = uid
            self.name = name
            self.builtIn = builtIn
            self.virtual = virtual
        }
    }

    /// Core Audio's own devices that are not microphones: the private aggregate it makes while an app records from the default
    /// input ("CADefaultDeviceAggregate-1234-5"), which would otherwise show up in the list, and be picked, under that name.
    public static func isPrivate(uid: String, name: String) -> Bool {
        uid.hasPrefix("CADefaultDeviceAggregate") || name.hasPrefix("CADefaultDeviceAggregate")
    }

    public static func pick(from devices: [Device], defaultUID: String?, chosenUID: String?, lidClosed: Bool) -> Device? {
        if let chosenUID, let chosen = devices.first(where: { $0.uid == chosenUID }) { return chosen }
        let fallback = devices.first { $0.uid == defaultUID }
        if let fallback, !(fallback.builtIn && lidClosed) { return fallback }
        return devices.first { !$0.builtIn && !$0.virtual }
            ?? fallback
            ?? devices.first
    }
}
