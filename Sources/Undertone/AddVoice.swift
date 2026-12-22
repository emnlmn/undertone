import AVFoundation
import SwiftUI
import UndertoneCore

/// The first card among the known voices: the calm sphere of a voice still to come, and what a click does.
struct AddVoiceCard: View {
    let action: () -> Void
    @State private var hovering = false
    @State private var figure = Figure()

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                FigureView(figure: figure, paused: !hovering)
                    .frame(width: 128, height: 128)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Style.light))
                    }
                Text("Add a Voice")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(height: 28)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PillPress())
        // Under the pointer it wakes, as it does when fn goes down.
        .onHover { hovering = $0; figure.held = $0 }
    }
}

/// Another person's voice, drawn as in the welcome: fn held while they speak, then their name.
struct AddVoice: View {
    let names: VoiceNames
    let close: () -> Void
    @State private var voice = FirstVoice()
    @State private var microphone = Permissions.microphone
    @State private var name = ""
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whose voice it may already be.
    private var known: String? {
        voice.print.flatMap { names.book.names(for: [0: $0], guessing: true)[0] }
    }
    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            FigureView(figure: voice.figure)
                .frame(width: 240, height: 240)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if voice.phase == .waiting { hold() } }
                    .onEnded { _ in voice.release() })
                .accessibilityElement()
                .accessibilityLabel("Voiceprint")
            ZStack(alignment: .top) {
                if voice.print != nil { naming.transition(.focus(reduceMotion)) } else { guide.transition(.focus(reduceMotion)) }
            }
            .padding(.top, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            HStack(spacing: 8) {
                Spacer()
                QuietButton(title: "Cancel", action: close).keyboardShortcut(.cancelAction)
                if voice.print != nil {
                    PrimaryButton(title: "Save", enabled: !trimmed.isEmpty) {
                        if let print = voice.print, !voice.pretended { names.introduce(print, as: trimmed) }
                        close()
                    }
                } else if microphone == .denied || microphone == .restricted {
                    PrimaryButton(title: "Open Settings") { Permissions.openMicrophoneSettings() }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .padding(.top, 32)
        .padding(.bottom, 24)
        .frame(width: 560, height: 500)
        .background(Style.paper)
        .foregroundStyle(.white)
        .tint(Style.light)
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? Style.fade : Style.shape, value: voice.print != nil)
        .onAppear {
            voice.prepare()
            KeyHold.shared.begin(voice, wants: { voice.phase == .waiting }, down: hold, up: { voice.release() })
        }
        .onDisappear {
            KeyHold.shared.end(voice)
            voice.close()
        }
        .onChange(of: voice.print != nil) { _, drawn in
            guard drawn else { return }
            if let known, name.isEmpty { name = known }
            DispatchQueue.main.async { focused = true }
        }
        // Allowed meanwhile in System Settings: macOS says nothing.
        .task {
            while !Task.isCancelled {
                microphone = Permissions.microphone
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task {
            if let flag = CommandLine.arguments.firstIndex(of: "--voice"), CommandLine.arguments.contains("--preview") {
                voice.play(path: CommandLine.arguments[flag + 1])
            }
        }
    }

    private var guide: some View {
        let ready = (String(localized: "Hold \(Shortcuts.shared.text(.dictate)) while they talk."), LocalizedStringKey("A few seconds are enough. Ask the person first."))
        return VStack(spacing: 0) {
            if voice.failed {
                Title(String(localized: "The voiceprint couldn’t be drawn."))
                QuietButton(title: "Retry") { voice.reset(); voice.prepare() }.padding(.top, 18)
            } else {
                VoiceGuide(voice: voice, microphone: microphone, opening: ready, ready: ready)
            }
        }
    }

    private var naming: some View {
        VStack(spacing: 0) {
            Title(String(localized: "Whose voice is this?"))
            VoiceNameField(name: $name, focused: $focused).padding(.top, 20)
            Group {
                if let known {
                    Text("It sounds like \(known). Saving it there makes them easier to recognize.")
                } else {
                    Text("Only the voiceprint is saved, on this Mac. The recording isn’t.")
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(Style.dim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
        }
    }

    private func hold() {
        guard microphone == .notDetermined else { return voice.press() }
        Task {
            _ = await Permissions.requestMicrophone()
            microphone = Permissions.microphone
        }
    }
}
