import AppIntents
import CoreSpotlight
import UniformTypeIdentifiers

// What macOS knows of the notes: each is an entity Spotlight can find, and there is one way to open it. This file uses nothing else of
// Undertone: scripts/bundle.sh compiles it once more on its own, to write the metadata without which macOS ignores an app's intents.

/// The way from macOS to the notes; the app fills it in when it starts.
@MainActor
enum NoteDoor {
    static var find: (@Sendable ([String]) async -> [NoteEntity])?
    static var recent: (@Sendable () async -> [NoteEntity])?
    /// Opens a note by its identifier. What was asked before the app was ready is done as soon as it is.
    static var open: ((String) -> Void)? {
        didSet {
            guard let open, let id = asked else { return }
            asked = nil
            open(id)
        }
    }
    private static var asked: String?

    static func enter(_ id: String) {
        if let open { open(id) } else { asked = id }
    }
}

/// A note as Spotlight shows it.
struct NoteEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Note"
    static let defaultQuery = NoteQuery()

    /// The file's name without its extension: it stays the same when the note is renamed.
    let id: String
    let title: String
    /// When it was taken, and who is in it.
    let line: String
    /// Everything said, and what was read on the shared screens.
    let text: String
    let words: [String]
    let date: Date
    let changed: Date

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(line)") }

    func describe(_ set: CSSearchableItemAttributeSet) -> CSSearchableItemAttributeSet {
        set.title = title
        set.displayName = title
        set.contentDescription = line
        set.textContent = text
        set.keywords = words
        set.contentCreationDate = date
        set.contentModificationDate = changed
        return set
    }

    /// For macOS 14, which has no indexed entities.
    var item: CSSearchableItem {
        let item = CSSearchableItem(uniqueIdentifier: id, domainIdentifier: "notes", attributeSet: describe(CSSearchableItemAttributeSet(contentType: .text)))
        item.expirationDate = .distantFuture
        return item
    }
}

@available(macOS 15.0, *)
extension NoteEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet { describe(defaultAttributeSet) }
}

struct NoteQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [NoteEntity] { await NoteDoor.find?(identifiers) ?? [] }
    func suggestedEntities() async throws -> [NoteEntity] { await NoteDoor.recent?() ?? [] }
}

struct OpenNote: OpenIntent {
    static let title: LocalizedStringResource = "Open Note"

    @Parameter(title: "Note") var target: NoteEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        NoteDoor.enter(target.id)
        return .result()
    }
}
