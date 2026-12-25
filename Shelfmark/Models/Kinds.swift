import Foundation
import Observation

/// A kind of library item, such as Book or Paper. The four built-in kinds can
/// be edited, and the reader can add their own.
nonisolated struct Kind: Codable, Identifiable, Hashable, Sendable {
    var id: String
    /// Singular, as in "Book".
    var name: String
    /// As shown on the filter bar, as in "Books".
    var plural: String
    var symbol: String
    /// How a cover is drawn when the item has no artwork.
    var style: ItemKind
    /// What belongs in this kind, in the reader's words. Used when labelling items automatically.
    var hint: String

    var label: String { name }

    static let builtIn: [Kind] = [
        Kind(id: "book", name: "Book", plural: "Books", symbol: "book.closed", style: .book,
             hint: "A published book, fiction or non-fiction"),
        Kind(id: "article", name: "Article", plural: "Articles", symbol: "text.alignleft", style: .article,
             hint: "A blog post, news story or web page saved for reading"),
        Kind(id: "paper", name: "Paper", plural: "Papers", symbol: "graduationcap", style: .paper,
             hint: "An academic or research paper, for example from arXiv or a journal"),
        Kind(id: "pdf", name: "PDF", plural: "PDFs", symbol: "doc.richtext", style: .pdf,
             hint: "Any other document, such as a manual, slides or a report"),
    ]

    /// Symbols offered when making a kind.
    static let symbols = [
        "book.closed", "text.alignleft", "graduationcap", "doc.richtext", "newspaper", "envelope",
        "wrench.and.screwdriver", "fork.knife", "music.note", "map", "chart.bar", "lightbulb",
        "hammer", "leaf", "theatermasks", "briefcase", "heart.text.square", "puzzlepiece",
    ]
}

/// The reader's list of kinds. Kept in the app's settings, not in the library
/// database, because it is a short list that items only refer to by id.
@Observable
final class Kinds {
    static let shared = Kinds()
    private static let key = "kinds.v1"

    private(set) var all: [Kind]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Kind].self, from: data), !saved.isEmpty {
            all = saved
        } else {
            all = Kind.builtIn
        }
    }

    /// The kind an item refers to. An id that no longer exists falls back to the first kind.
    func kind(id: String) -> Kind {
        all.first { $0.id == id } ?? all.first ?? Kind.builtIn[0]
    }

    func contains(id: String) -> Bool {
        all.contains { $0.id == id }
    }

    func save(_ kind: Kind) {
        if let index = all.firstIndex(where: { $0.id == kind.id }) {
            all[index] = kind
        } else {
            all.append(kind)
        }
        persist()
    }

    /// The last kind cannot be removed: every item needs one.
    func remove(id: String) {
        guard all.count > 1 else { return }
        all.removeAll { $0.id == id }
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        all.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func restoreBuiltIn() {
        for kind in Kind.builtIn where !contains(id: kind.id) { all.append(kind) }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
