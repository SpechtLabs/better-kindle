import Foundation
import SwiftData

/// How an item's cover is drawn when it has no artwork, and the ids of the four
/// built-in kinds. The kinds a reader sees and edits are `Kind` values.
nonisolated enum ItemKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case book, article, paper, pdf

    var id: String { rawValue }

    var label: String {
        switch self {
        case .book: "Book"
        case .article: "Article"
        case .paper: "Paper"
        case .pdf: "PDF"
        }
    }

    var plural: String {
        switch self {
        case .book: "Books"
        case .article: "Articles"
        case .paper: "Papers"
        case .pdf: "PDFs"
        }
    }

    var symbol: String {
        switch self {
        case .book: "book.closed"
        case .article: "text.alignleft"
        case .paper: "graduationcap"
        case .pdf: "doc.richtext"
        }
    }

    static func infer(title: String, isDocument: Bool) -> ItemKind {
        guard isDocument else { return .book }
        let lower = title.lowercased()
        if lower.contains("arxiv") || title.range(of: #"\b\d{4}\.\d{4,5}(v\d+)?\b"#, options: .regularExpression) != nil {
            return .paper
        }
        if lower.hasSuffix(".pdf") || lower.contains(".pdf") {
            return .pdf
        }
        return .article
    }
}

@Model
final class LibraryItem {
    @Attribute(.unique) var asin: String
    var title: String
    /// A title the user typed to replace a messy one. Never sent to Amazon.
    var customTitle: String?
    var authors: String
    var kindRaw: String
    var coverURLString: String?
    @Attribute(.externalStorage) var customCover: Data?
    var acquiredAt: Date
    var isRead: Bool
    var isSample: Bool
    /// Amazon's own type name for the item; collection requests have to send it back.
    var amazonCategory: String?
    /// Who chose the kind: "" for the title rules, "model" for the on-device
    /// model, "reader" once it was picked by hand. A reader's choice is never replaced.
    var kindSource: String = ""
    var collections: [ShelfCollection] = []

    init(asin: String, title: String, authors: String, kind: ItemKind, coverURL: String? = nil,
         acquiredAt: Date, isRead: Bool = false, isSample: Bool = false) {
        self.asin = asin
        self.title = title
        self.authors = authors
        self.kindRaw = kind.rawValue
        self.coverURLString = coverURL
        self.acquiredAt = acquiredAt
        self.isRead = isRead
        self.isSample = isSample
    }

    @MainActor var kind: Kind {
        get { Kinds.shared.kind(id: kindRaw) }
        set { kindRaw = newValue.id }
    }

    @MainActor var style: ItemKind { kind.style }

    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        return title
    }

    var coverURL: URL? { coverURLString.flatMap(URL.init(string:)) }

    func isIn(_ collection: ShelfCollection) -> Bool {
        collections.contains { $0.id == collection.id }
    }
}

@Model
final class ShelfCollection {
    var id: UUID
    var name: String
    var inkRaw: String
    var createdAt: Date
    /// Amazon's id once the collection exists on the Kindle account.
    var remoteID: String?
    var remoteLocale: String?
    /// The name and members Amazon had at the last sync. The difference from
    /// the current name and members is what still has to be sent.
    var syncedName: String?
    var syncedASINs: [String] = []
    @Relationship(inverse: \LibraryItem.collections) var items: [LibraryItem] = []

    init(name: String, ink: Ink) {
        self.id = UUID()
        self.name = name
        self.inkRaw = ink.rawValue
        self.createdAt = .now
    }

    var ink: Ink {
        get { Ink(rawValue: inkRaw) ?? .cobalt }
        set { inkRaw = newValue.rawValue }
    }

    /// Newest first, which is also the order covers appear on a stack.
    var sortedItems: [LibraryItem] {
        items.sorted { $0.acquiredAt > $1.acquiredAt }
    }
}

/// Which slice of the library a screen shows.
nonisolated enum Shelf: Hashable, Sendable {
    case all
    case unsorted
    /// A kind, by its id.
    case kind(String)
    case collection(UUID)
}

/// All changes to collections go through here so every screen behaves the same.
enum Library {
    /// Posted after any change to collections, so it can be sent to Amazon.
    static let didChange = Notification.Name("Library.didChange")
    static let pendingDeletesKey = "amazon.pendingCollectionDeletes"

    static func setMembership(_ items: [LibraryItem], in collection: ShelfCollection, member: Bool) {
        for item in items {
            if member {
                if !item.isIn(collection) { item.collections.append(collection) }
            } else {
                item.collections.removeAll { $0.id == collection.id }
            }
        }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func rename(_ collection: ShelfCollection, to name: String, ink: Ink) {
        collection.name = name
        collection.ink = ink
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func delete(_ collection: ShelfCollection, in context: ModelContext) {
        if let remoteID = collection.remoteID {
            // Remembered until Amazon confirms the delete.
            var pending = UserDefaults.standard.stringArray(forKey: pendingDeletesKey) ?? []
            pending.append(remoteID)
            UserDefaults.standard.set(pending, forKey: pendingDeletesKey)
        }
        context.delete(collection)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func toggle(_ item: LibraryItem, in collection: ShelfCollection) {
        setMembership([item], in: collection, member: !item.isIn(collection))
    }

    @discardableResult
    static func createCollection(named name: String, ink: Ink? = nil, in context: ModelContext) -> ShelfCollection {
        let existing = (try? context.fetchCount(FetchDescriptor<ShelfCollection>())) ?? 0
        let collection = ShelfCollection(name: name, ink: ink ?? Ink.allCases[existing % Ink.allCases.count])
        context.insert(collection)
        NotificationCenter.default.post(name: didChange, object: nil)
        return collection
    }

    static func items(matching asins: [String], in context: ModelContext) -> [LibraryItem] {
        let wanted = Set(asins)
        let all = (try? context.fetch(FetchDescriptor<LibraryItem>())) ?? []
        return all.filter { wanted.contains($0.asin) }
    }
}

/// Text payload used when covers are dragged onto a collection.
nonisolated enum DragPayload {
    private static let prefix = "shelfmark-items:"

    static func encode(_ asins: [String]) -> String { prefix + asins.joined(separator: ",") }

    static func decode(_ strings: [String]) -> [String] {
        strings.flatMap { string -> [String] in
            guard string.hasPrefix(prefix) else { return [] }
            return string.dropFirst(prefix.count).split(separator: ",").map(String.init)
        }
    }
}
