import Testing
@testable import UndertoneCore

@Suite struct MicrophoneChoiceTests {
    let builtIn = MicrophoneChoice.Device(uid: "BuiltIn", name: "MacBook Pro Microphone", builtIn: true, virtual: false)
    let teams = MicrophoneChoice.Device(uid: "Teams", name: "Microsoft Teams Audio", builtIn: false, virtual: true)
    let iPhone = MicrophoneChoice.Device(uid: "iPhone", name: "iPhone Microphone", builtIn: false, virtual: false)

    @Test func theDefaultWithTheLidOpen() {
        let pick = MicrophoneChoice.pick(from: [iPhone, builtIn, teams], defaultUID: "BuiltIn", chosenUID: nil, lidClosed: false)
        #expect(pick == builtIn)
    }

    @Test func notTheBuiltInMicrophoneWithTheLidClosed() {
        // The owner's Mac in clamshell: the default stays the built-in microphone, which hears nothing.
        let pick = MicrophoneChoice.pick(from: [teams, builtIn, iPhone], defaultUID: "BuiltIn", chosenUID: nil, lidClosed: true)
        #expect(pick == iPhone)
    }

    @Test func neverAVirtualInputOnItsOwn() {
        // Teams Audio carries no voice: with the lid closed and no other microphone, the default stays, and its silence is told.
        let pick = MicrophoneChoice.pick(from: [builtIn, teams], defaultUID: "BuiltIn", chosenUID: nil, lidClosed: true)
        #expect(pick == builtIn)
    }

    @Test func theOwnersChoiceWins() {
        let pick = MicrophoneChoice.pick(from: [builtIn, iPhone], defaultUID: "iPhone", chosenUID: "BuiltIn", lidClosed: true)
        #expect(pick == builtIn)
    }

    @Test func aChoiceThatIsGoneFallsBackToTheRule() {
        let pick = MicrophoneChoice.pick(from: [builtIn, iPhone], defaultUID: "BuiltIn", chosenUID: "USB", lidClosed: true)
        #expect(pick == iPhone)
    }

    @Test func anExternalDefaultIsKeptWithTheLidClosed() {
        let pick = MicrophoneChoice.pick(from: [builtIn, iPhone, teams], defaultUID: "Teams", chosenUID: nil, lidClosed: true)
        #expect(pick == teams)
    }

    @Test func coreAudioPrivateAggregateIsNotAMicrophone() {
        #expect(MicrophoneChoice.isPrivate(uid: "CADefaultDeviceAggregate-45813-0", name: "CADefaultDeviceAggregate-45813-0"))
        #expect(!MicrophoneChoice.isPrivate(uid: "BuiltInMicrophoneDevice", name: "Microfono MacBook Pro"))
    }
}
