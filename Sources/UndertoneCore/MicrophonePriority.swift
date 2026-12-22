import Foundation

/// Which microphone a dictation uses: the first one in the owner's list that can hear now. Pure: the devices and the Mac's state
/// come in.
///
/// The list keeps every microphone the Mac has had, best first, connected or not. Two of them are passed over:
/// - the built-in one while the lid is closed (clamshell): macOS keeps it there, and it hears nothing;
/// - a virtual one (Teams, Zoom, loopback drivers), which carries no voice, until the owner moves it above a real one.
/// If none is left, the first real microphone connected is used, so that its silence is told.
public struct MicrophonePriority: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case builtIn, iPhone, bluetooth, usb, virtual, other
    }

    public struct Microphone: Codable, Equatable, Identifiable, Sendable {
        public var uid: String
        public var name: String
        public var kind: Kind
        public var id: String { uid }

        public init(uid: String, name: String, kind: Kind) {
            self.uid = uid
            self.name = name
            self.kind = kind
        }
    }

    public enum Status: Equatable, Sendable {
        /// The next dictation records from it.
        case inUse
        case connected
        case notConnected
        case lidClosed
        /// A virtual one that was never moved up: passed over.
        case virtual
    }

    /// Best first.
    public private(set) var microphones: [Microphone] = []
    /// Arrived after the list was made and not seen on the page yet.
    public private(set) var new: Set<String> = []
    /// The virtual ones the owner put above a real one: used like any other.
    private var trusted: Set<String> = []

    public init() {}

    /// Core Audio's own devices that are not microphones: the private aggregate it makes while an app records from the default
    /// input ("CADefaultDeviceAggregate-1234-5"), which would otherwise show up in the list, and be picked, under that name.
    public static func isPrivate(uid: String, name: String) -> Bool {
        uid.hasPrefix("CADefaultDeviceAggregate") || name.hasPrefix("CADefaultDeviceAggregate")
    }

    /// Takes in what is connected now.
    ///
    /// The first time, this makes the list: `first` (the one used until now), then the other real ones, the built-in one, the
    /// virtual ones. After that a newcomer goes to the bottom, above the virtual ones that are passed over, and is marked new:
    /// it never gets ahead of the owner's order by itself.
    public mutating func learn(_ connected: [Microphone], first: String? = nil) {
        guard !microphones.isEmpty else {
            let rank: (Kind) -> Int = { $0 == .virtual ? 2 : $0 == .builtIn ? 1 : 0 }
            microphones = connected.enumerated()
                .sorted { (rank($0.element.kind), $0.offset) < (rank($1.element.kind), $1.offset) }
                .map(\.element)
            if let first { move(first, to: 0) }
            return
        }
        let here = Set(connected.map(\.uid))
        for microphone in connected {
            if let index = microphones.firstIndex(where: { $0.uid == microphone.uid }) {
                microphones[index] = microphone
            } else if let index = microphones.firstIndex(where: {
                // A USB microphone without a serial number is another device to Core Audio on another port: it keeps its place.
                $0.name == microphone.name && $0.kind == microphone.kind && !here.contains($0.uid)
            }) {
                let old = microphones[index].uid
                if new.remove(old) != nil { new.insert(microphone.uid) }
                if trusted.remove(old) != nil { trusted.insert(microphone.uid) }
                microphones[index] = microphone
            } else if microphone.kind == .virtual {
                microphones.append(microphone)
            } else {
                microphones.insert(microphone, at: (microphones.lastIndex { !passedOver($0) } ?? -1) + 1)
                new.insert(microphone.uid)
            }
        }
    }

    public func pick(connected: Set<String>, lidClosed: Bool) -> Microphone? {
        let here = microphones.filter { connected.contains($0.uid) }
        return here.first { !passedOver($0) && !($0.kind == .builtIn && lidClosed) }
            ?? here.first { $0.kind != .virtual }
            ?? here.first
    }

    public func status(of microphone: Microphone, connected: Set<String>, lidClosed: Bool) -> Status {
        if !connected.contains(microphone.uid) { return .notConnected }
        if pick(connected: connected, lidClosed: lidClosed)?.uid == microphone.uid { return .inUse }
        if microphone.kind == .builtIn, lidClosed { return .lidClosed }
        if passedOver(microphone) { return .virtual }
        return .connected
    }

    /// The owner puts a microphone at `index`.
    public mutating func move(_ uid: String, to index: Int) {
        guard let from = microphones.firstIndex(where: { $0.uid == uid }) else { return }
        let to = min(max(index, 0), microphones.count - 1)
        guard to != from else { return }
        let microphone = microphones.remove(at: from)
        microphones.insert(microphone, at: to)
        new.remove(uid)
        if microphone.kind == .virtual {
            if microphones[(to + 1)...].contains(where: { $0.kind != .virtual }) { trusted.insert(uid) } else { trusted.remove(uid) }
        }
    }

    public mutating func forget(_ uid: String) {
        microphones.removeAll { $0.uid == uid }
        new.remove(uid)
        trusted.remove(uid)
    }

    /// The owner has seen the newcomers.
    public mutating func seen() {
        new = []
    }

    private func passedOver(_ microphone: Microphone) -> Bool {
        microphone.kind == .virtual && !trusted.contains(microphone.uid)
    }
}
