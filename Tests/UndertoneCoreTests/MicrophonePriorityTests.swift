import Foundation
import Testing
@testable import UndertoneCore

@Suite struct MicrophonePriorityTests {
    typealias Microphone = MicrophonePriority.Microphone

    let builtIn = Microphone(uid: "BuiltIn", name: "MacBook Pro Microphone", kind: .builtIn)
    let teams = Microphone(uid: "Teams", name: "Microsoft Teams Audio", kind: .virtual)
    let iPhone = Microphone(uid: "iPhone", name: "iPhone Microphone", kind: .iPhone)
    let razer = Microphone(uid: "Razer:1", name: "Razer Seiren V3 Mini", kind: .usb)

    /// A list made with everything connected, the built-in one in use.
    func list(first: String? = nil, _ microphones: [Microphone]? = nil) -> MicrophonePriority {
        var list = MicrophonePriority()
        list.learn(microphones ?? [teams, builtIn, iPhone, razer], first: first)
        return list
    }

    func uids(_ list: MicrophonePriority) -> [String] { list.microphones.map(\.uid) }

    @Test func theFirstListStartsWithTheOneInUse() {
        #expect(uids(list(first: "Razer:1")) == ["Razer:1", "iPhone", "BuiltIn", "Teams"])
        #expect(uids(list(first: "BuiltIn")) == ["BuiltIn", "iPhone", "Razer:1", "Teams"])
        #expect(uids(list()) == ["iPhone", "Razer:1", "BuiltIn", "Teams"])
        #expect(list(first: "Razer:1").new.isEmpty)
    }

    @Test func theHighestOneConnectedWins() {
        let list = list(first: "Razer:1")
        #expect(list.pick(connected: ["Razer:1", "iPhone", "BuiltIn"], lidClosed: false) == razer)
        #expect(list.pick(connected: ["iPhone", "BuiltIn"], lidClosed: false) == iPhone)
        #expect(list.pick(connected: ["BuiltIn", "Teams"], lidClosed: false) == builtIn)
        #expect(list.pick(connected: [], lidClosed: false) == nil)
    }

    @Test func notTheBuiltInMicrophoneWithTheLidClosed() {
        // In clamshell the built-in microphone stays there and hears nothing, even at the top of the list.
        let list = list(first: "BuiltIn")
        #expect(list.pick(connected: ["BuiltIn", "iPhone"], lidClosed: true) == iPhone)
        #expect(list.status(of: builtIn, connected: ["BuiltIn", "iPhone"], lidClosed: true) == .lidClosed)
    }

    @Test func aVirtualInputIsPassedOverUntilTheOwnerMovesItUp() {
        var list = list()
        // Teams Audio carries no voice: with the lid closed and nothing else, the built-in one stays, and its silence is told.
        #expect(list.pick(connected: ["BuiltIn", "Teams"], lidClosed: true) == builtIn)
        list.move("Teams", to: 2)
        #expect(uids(list) == ["iPhone", "Razer:1", "Teams", "BuiltIn"])
        #expect(list.pick(connected: ["BuiltIn", "Teams"], lidClosed: false) == teams)
    }

    @Test func movingARealOneBelowAVirtualOneDoesNotPutItInUse() {
        var list = list()
        list.move("BuiltIn", to: 3)
        #expect(uids(list) == ["iPhone", "Razer:1", "Teams", "BuiltIn"])
        #expect(list.pick(connected: ["BuiltIn", "Teams"], lidClosed: false) == builtIn)
        #expect(list.status(of: teams, connected: ["BuiltIn", "Teams"], lidClosed: false) == .virtual)
    }

    @Test func aVirtualInputMovedBackToTheBottomIsPassedOverAgain() {
        var list = list()
        list.move("Teams", to: 0)
        #expect(list.pick(connected: ["BuiltIn", "Teams"], lidClosed: false) == teams)
        list.move("Teams", to: 3)
        #expect(list.pick(connected: ["BuiltIn", "Teams"], lidClosed: false) == builtIn)
    }

    @Test func aNewcomerGoesToTheBottomAndIsNew() {
        var list = list(first: "BuiltIn", [builtIn, teams])
        list.learn([builtIn, teams, iPhone])
        #expect(uids(list) == ["BuiltIn", "iPhone", "Teams"])
        #expect(list.new == ["iPhone"])
        #expect(list.pick(connected: ["BuiltIn", "iPhone"], lidClosed: false) == builtIn)
        list.seen()
        #expect(list.new.isEmpty)
    }

    @Test func aDisconnectedOneKeepsItsPlace() {
        var list = list(first: "Razer:1")
        list.learn([builtIn])
        #expect(uids(list) == ["Razer:1", "iPhone", "BuiltIn", "Teams"])
        #expect(list.status(of: razer, connected: ["BuiltIn"], lidClosed: false) == .notConnected)
        #expect(list.status(of: builtIn, connected: ["BuiltIn"], lidClosed: false) == .inUse)
    }

    @Test func theSameMicrophoneOnAnotherPortKeepsItsPlace() {
        var list = list(first: "Razer:1")
        let moved = Microphone(uid: "Razer:2", name: razer.name, kind: .usb)
        list.learn([builtIn, moved])
        #expect(uids(list) == ["Razer:2", "iPhone", "BuiltIn", "Teams"])
        #expect(list.new.isEmpty)
    }

    @Test func twoAlikeConnectedAtOnceAreTwo() {
        var list = list(first: "Razer:1")
        list.learn([razer, Microphone(uid: "Razer:2", name: razer.name, kind: .usb)])
        #expect(uids(list) == ["Razer:1", "iPhone", "BuiltIn", "Razer:2", "Teams"])
    }

    @Test func aForgottenOneComesBackAsNew() {
        var list = list(first: "Razer:1")
        list.forget("Razer:1")
        #expect(uids(list) == ["iPhone", "BuiltIn", "Teams"])
        list.learn([razer])
        #expect(uids(list) == ["iPhone", "BuiltIn", "Razer:1", "Teams"])
        #expect(list.new == ["Razer:1"])
    }

    @Test func theListIsKept() throws {
        var list = list()
        list.move("Teams", to: 0)
        let kept = try JSONDecoder().decode(MicrophonePriority.self, from: JSONEncoder().encode(list))
        #expect(kept == list)
        #expect(kept.pick(connected: ["BuiltIn", "Teams"], lidClosed: false) == teams)
    }

    @Test func coreAudioPrivateAggregateIsNotAMicrophone() {
        #expect(MicrophonePriority.isPrivate(uid: "CADefaultDeviceAggregate-45813-0", name: "CADefaultDeviceAggregate-45813-0"))
        #expect(!MicrophonePriority.isPrivate(uid: "BuiltInMicrophoneDevice", name: "Microfono MacBook Pro"))
    }
}
