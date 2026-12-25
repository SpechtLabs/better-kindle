import Foundation
import FoundationModels
import SwiftData

/// Uses Apple Intelligence on the device to do two jobs:
/// suggest a collection for items that are not in one yet, judging by what the
/// collections already hold, and label each item with a kind (book, article,
/// paper, or any kind the reader has defined).
///
/// Nothing leaves the device. Without Apple Intelligence there are no
/// suggestions, and kinds come from the simple title rules in `ItemKind.infer`.
@Observable
final class Classifier {
    static let shared = Classifier()
    static let suggestsKey = "classifier.suggestCollections"
    static let labelsKey = "classifier.labelKinds"

    /// Suggested collection per item, by ASIN. A missing key means no match.
    private(set) var suggestions: [String: UUID] = [:]
    private(set) var isSuggesting = false
    private(set) var isLabelling = false
    private var answered: Set<String> = []
    private var fingerprint = 0

    static var suggestsCollections: Bool {
        UserDefaults.standard.object(forKey: suggestsKey) as? Bool ?? true
    }

    static var labelsKinds: Bool {
        UserDefaults.standard.object(forKey: labelsKey) as? Bool ?? true
    }

    enum Availability: Equatable {
        case ready
        /// The device supports Apple Intelligence but it is switched off.
        case switchedOff
        /// The model is still downloading or preparing.
        case preparing
        case unsupported
    }

    var availability: Availability {
        switch SystemLanguageModel.default.availability {
        case .available: .ready
        case .unavailable(.appleIntelligenceNotEnabled): .switchedOff
        case .unavailable(.modelNotReady): .preparing
        case .unavailable: .unsupported
        }
    }

    var isReady: Bool { availability == .ready }

    // MARK: Collections

    func suggestion(for item: LibraryItem, among collections: [ShelfCollection]) -> ShelfCollection? {
        guard Self.suggestsCollections, let id = suggestions[item.asin] else { return nil }
        return collections.first { $0.id == id }
    }

    /// Works out suggestions for `items`. Results appear in `suggestions` one by
    /// one, so the screen can show the first ones while the rest are computed.
    func suggest(for items: [LibraryItem], collections: [ShelfCollection]) async {
        guard Self.suggestsCollections, isReady, !collections.isEmpty, !isSuggesting else { return }

        let shelves = collections.map { collection in
            ShelfSnapshot(id: collection.id, name: collection.name,
                          titles: collection.sortedItems.map { Self.describe($0) })
        }
        // Anything learned before the collections changed is out of date.
        let now = shelves.hashValue
        if now != fingerprint {
            fingerprint = now
            suggestions.removeAll()
            answered.removeAll()
        }
        let pending = items
            .filter { !answered.contains($0.asin) }
            .map { ItemSnapshot(asin: $0.asin, text: Self.describe($0)) }
        guard !pending.isEmpty else { return }

        isSuggesting = true
        defer { isSuggesting = false }
        for item in pending {
            if Task.isCancelled { return }
            // No answer means the model failed; the item is asked again next time.
            guard let answer = await Self.pickShelf(for: item, shelves: shelves) else { continue }
            answered.insert(item.asin)
            if let pick = answer.pick { suggestions[item.asin] = pick }
        }
    }

    private static func describe(_ item: LibraryItem) -> String {
        let title = String(item.displayTitle.prefix(90))
        return item.authors.isEmpty ? title : "\(title), by \(String(item.authors.prefix(40)))"
    }

    private nonisolated struct ShelfAnswer: Sendable {
        let pick: UUID?
    }

    private static let noneOfThese = "None of these"

    /// Returns nil when the model could not answer.
    private static func pickShelf(for item: ItemSnapshot, shelves: [ShelfSnapshot]) async -> ShelfAnswer? {
        // The on-device model has a small context window, so the prompt stays short.
        let listed = Array(shelves.prefix(24))
        var prompt = "The reader's collections and some of what each holds:\n"
        for shelf in listed {
            let examples = shelf.titles.prefix(5).map { "\"\($0)\"" }.joined(separator: "; ")
            prompt += "- \(shelf.name)" + (examples.isEmpty ? "\n" : ": \(examples)\n")
        }
        prompt += "\nNew item: \"\(item.text)\"\n"
        prompt += "Which collection does the new item belong in?"

        let instructions = """
            You help a reader file books, articles and papers into their own collections. \
            Judge by subject, using what you know about the title and what each collection already holds. \
            Answer with the collection that fits best. Answer "\(noneOfThese)" only when no collection is related at all.
            """
        // The answer is limited to the collection names, so it cannot invent one.
        guard let name = await choose(from: listed.map(\.name) + [noneOfThese], instructions: instructions, prompt: prompt) else {
            return nil
        }
        return ShelfAnswer(pick: listed.first { $0.name == name }?.id)
    }

    // MARK: Kinds

    /// Labels every item whose kind was neither picked by the reader nor
    /// already chosen by the model. Pass `again` to relabel the model's own choices too.
    func labelKinds(in context: ModelContext, again: Bool = false) async {
        guard Self.labelsKinds, isReady, !isLabelling else { return }
        let items = (try? context.fetch(FetchDescriptor<LibraryItem>())) ?? []
        let pending = items.filter { $0.kindSource == "" || (again && $0.kindSource == "model") }
        guard !pending.isEmpty else { return }

        isLabelling = true
        defer { isLabelling = false }
        let kinds = Kinds.shared.all
        for item in pending {
            if Task.isCancelled { break }
            let isDocument = item.amazonCategory != "KindleEBook"
            // Something bought in the Kindle store is a book, so only book-like kinds are offered for it.
            let options = isDocument ? kinds : kinds.filter { $0.style == .book }
            if options.count == 1 {
                item.kindRaw = options[0].id
                item.kindSource = "model"
                continue
            }
            guard options.count > 1,
                  let id = await Self.pickKind(for: Self.describe(item), isDocument: isDocument, options: options) else { continue }
            // The reader may have picked a kind by hand while the model was thinking.
            guard item.kindSource != "reader" else { continue }
            item.kindRaw = id
            item.kindSource = "model"
        }
        try? context.save()
    }

    private static func pickKind(for text: String, isDocument: Bool, options: [Kind]) async -> String? {
        var prompt = "Kinds:\n"
        for kind in options {
            prompt += "- \(kind.name)" + (kind.hint.isEmpty ? "\n" : ": \(kind.hint)\n")
        }
        prompt += "\nItem: \"\(text)\"\n"
        prompt += isDocument
            ? "The reader sent it to their Kindle as a personal document, so it is most likely not a published book.\n"
            : "It was bought in the Kindle store.\n"
        prompt += "Which kind is it?"
        let instructions = """
            You label the items in a reader's Kindle library by kind. \
            Choose the kind whose description fits the item best.
            """
        guard let name = await choose(from: options.map(\.name), instructions: instructions, prompt: prompt) else { return nil }
        return options.first { $0.name == name }?.id
    }

    // MARK: The model

    /// The most recent reason the model gave no answer, shown when checking suggestions.
    private(set) static var lastFailure: String?

    /// Asks the on-device model to pick exactly one of `options`.
    private static func choose(from options: [String], instructions: String, prompt: String) async -> String? {
        do {
            let session = LanguageModelSession(instructions: instructions)
            let choice = DynamicGenerationSchema(name: "Answer", anyOf: options)
            let schema = try GenerationSchema(root: choice, dependencies: [])
            let response = try await session.respond(to: prompt, schema: schema)
            return try response.content.value(String.self)
        } catch {
            lastFailure = String(describing: error)
            return nil
        }
    }

    // MARK: Checking how good the suggestions are

    nonisolated struct Check: Identifiable, Sendable {
        enum Outcome: Sendable { case right, wrong, silent, failed }
        let id: String
        let title: String
        let actual: String
        let suggested: String?
        let outcome: Outcome
    }

    /// Hides each filed item from its collections in turn, asks where it
    /// belongs, and compares the answer with where it really is.
    func check(items: [LibraryItem], collections: [ShelfCollection], progress: (Check) -> Void) async {
        for item in items.filter({ !$0.collections.isEmpty }).prefix(60) {
            if Task.isCancelled { return }
            let shelves = collections.map { collection in
                ShelfSnapshot(id: collection.id, name: collection.name,
                              titles: collection.sortedItems.filter { $0.asin != item.asin }.map { Self.describe($0) })
            }
            let answer = await Self.pickShelf(for: ItemSnapshot(asin: item.asin, text: Self.describe(item)), shelves: shelves)
            let suggested = collections.first { $0.id == answer?.pick }
            let outcome: Check.Outcome = if answer == nil {
                .failed
            } else if let suggested {
                item.isIn(suggested) ? .right : .wrong
            } else {
                .silent
            }
            progress(Check(id: item.asin, title: item.displayTitle,
                           actual: item.collections.map(\.name).sorted().joined(separator: ", "),
                           suggested: suggested?.name, outcome: outcome))
        }
    }
}

nonisolated struct ItemSnapshot: Sendable, Hashable {
    let asin: String
    let text: String
}

nonisolated struct ShelfSnapshot: Sendable, Hashable {
    let id: UUID
    let name: String
    let titles: [String]
}
