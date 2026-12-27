import SwiftUI

/// A note from a recording: opened beside New Note, or by a file held over the window. The sphere lights up when there is something to take.
struct AudioCard: View {
    let desk: Desk
    @State private var figure = Figure()
    @State private var near = false

    var body: some View {
        ZStack {
            Style.paper.opacity(0.72).contentShape(Rectangle()).onTapGesture { desk.askAudio(false) }.accessibilityHidden(true)
            // In a low window the words come first.
            ViewThatFits(in: .vertical) {
                VStack(spacing: 16) {
                    FigureView(figure: figure).frame(width: 200, height: 200)
                        .accessibilityHidden(true)
                    words
                }
                words
            }
            .multilineTextAlignment(.center)
            .padding(28)
            .frame(maxWidth: 380)
            .background(shape.fill(Style.paper))
            .overlay { shape.strokeBorder(Style.ink.opacity(0.16), lineWidth: 1) }
            .overlay(alignment: .topTrailing) {
                SymbolButton(symbol: "xmark", label: "Close", small: true) { desk.askAudio(false) }.padding(12).opacity(desk.dropping ? 0 : 1)
            }
            .padding(.horizontal, 24)
            .padding(.top, NotePage.bar)
            .padding(.bottom, 24)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .onAppear { light() }
        .onChange(of: near) { light() }
        .onChange(of: desk.dropping) {
            light()
            if desk.dropping { figure.pluff() }
        }
    }

    private var words: some View {
        VStack(spacing: 0) {
            Text(desk.dropping ? "Let go to make the note" : "Note from Audio")
                .font(.system(size: 20, weight: .semibold)).tracking(-0.3)
                .accessibilityAddTraits(.isHeader)
            Text(desk.dropping ? "Undertone writes it down and tells the voices apart, on this Mac."
                : "Drop a recording here. Undertone writes it down and tells the voices apart, on this Mac.")
                .font(.system(size: 14)).foregroundStyle(Style.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            // It keeps its place while a file is held over the window: nothing moves under the pointer.
            PrimaryButton(title: "Choose a File…", isDefault: true) { desk.chooseAudio() }
                .onHover { near = $0 }
                .opacity(desk.dropping ? 0 : 1)
                .overlay {
                    if desk.dropping { Text("M4A, MP3, WAV and others").font(.system(size: 13, weight: .medium)).fixedSize() }
                }
                .padding(.top, 20)
        }
    }

    private func light() { figure.held = near || desk.dropping }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }
}
