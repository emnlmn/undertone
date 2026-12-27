import SwiftUI
import UndertoneCore

/// A note from a recording: opened beside New Note, or by a file held over the window. The sphere lights up when there is something to take.
struct AudioCard: View {
    let desk: Desk
    @State private var figure = Figure()
    @State private var near = false

    var body: some View {
        ZStack {
            Style.paper.opacity(0.72).contentShape(Rectangle()).onTapGesture { desk.askAudio(false) }.accessibilityHidden(true)
            Group {
                if desk.recordings.isEmpty { empty } else { files }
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

    private var empty: some View {
        // In a low window the words come first.
        ViewThatFits(in: .vertical) {
            VStack(spacing: 16) {
                FigureView(figure: figure).frame(width: 200, height: 200)
                    .accessibilityHidden(true)
                words
            }
            words
        }
    }

    /// Several recordings: in the order they were made, which the owner can correct, and whether they are one note or many.
    private var files: some View {
        VStack(spacing: 0) {
            Text(desk.dropping ? "Let go to add them" : "\(desk.recordings.count) Recordings")
                .font(.system(size: 20, weight: .semibold)).tracking(-0.3)
                .accessibilityAddTraits(.isHeader)
            Text(desk.addingTo != nil ? "In the order they were recorded. They go on at the end of “\(desk.addingTo?.shownTitle ?? "")”."
                : "In the order they were recorded. One note joins them, as pieces of the same conversation.")
                .font(.system(size: 14)).foregroundStyle(Style.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(desk.recordings.enumerated()), id: \.element.id) { index, file in row(index, file) }
                }
            }
            .frame(maxHeight: min(CGFloat(desk.recordings.count), 5.5) * Self.row)
            .padding(.top, 16)
            HStack(spacing: 8) {
                if desk.addingTo == nil { QuietButton(title: "A Note Each") { desk.importAudio(desk.recordings.map { [$0] }) } }
                PrimaryButton(title: desk.addingTo == nil ? "One Note" : "Add to the Note", isDefault: true) { desk.importAudio([desk.recordings]) }
            }
            .padding(.top, 20)
        }
    }

    private static let row: CGFloat = 44

    private func row(_ index: Int, _ file: Recording) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: "\(index + 1)").font(.system(size: 13).monospacedDigit()).foregroundStyle(Style.dim).frame(minWidth: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: AudioImport.title(of: file.url)).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if let date = file.date {
                    Text(date, format: .dateTime.day().month().hour().minute()).font(.system(size: 12)).foregroundStyle(Style.dim)
                }
            }
            Spacer(minLength: 0)
            SymbolButton(symbol: "chevron.up", label: "Move Up", small: true) {
                withAnimation(Style.fade) { desk.recordings.swapAt(index, index - 1) }
            }
            .disabled(index == 0).opacity(index == 0 ? 0 : 1)
            SymbolButton(symbol: "xmark", label: "Leave Out", small: true) {
                withAnimation(Style.fade) { _ = desk.recordings.remove(at: index) }
            }
        }
        .frame(height: Self.row)
    }

    private var words: some View {
        VStack(spacing: 0) {
            Text(desk.addingTo != nil ? desk.dropping ? "Let go to add it" : "Add Audio to the Note" : desk.dropping ? "Let go to make the note" : "Note from Audio")
                .font(.system(size: 20, weight: .semibold)).tracking(-0.3)
                .accessibilityAddTraits(.isHeader)
            Text(desk.addingTo != nil ? "Drop a recording here: it goes on at the end of “\(desk.addingTo?.shownTitle ?? "")”."
                : desk.dropping ? "Undertone writes them down and tells the voices apart, on this Mac."
                : "Drop one or more recordings here. Undertone writes them down and tells the voices apart, on this Mac.")
                .font(.system(size: 14)).foregroundStyle(Style.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            // It keeps its place while a file is held over the window: nothing moves under the pointer.
            PrimaryButton(title: "Choose Files…", isDefault: true) { desk.chooseAudio() }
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
