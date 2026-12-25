import Foundation
import SwiftData

/// A made-up library for trying the app before signing in.
enum SampleLibrary {
    private struct Seed {
        let title: String
        let authors: String
        let kind: ItemKind
        let collections: [String]
    }

    private static let seeds: [Seed] = [
        Seed(title: "Attention Is All You Need (arXiv 1706.03762)", authors: "Vaswani, Shazeer, Parmar et al.", kind: .paper, collections: ["Papers"]),
        Seed(title: "How we made our CI four times faster", authors: "engineering.example.com", kind: .article, collections: []),
        Seed(title: "A Fire Upon the Deep", authors: "Vernor Vinge", kind: .book, collections: ["Science fiction"]),
        Seed(title: "The Tail at Scale", authors: "Jeffrey Dean, Luiz André Barroso", kind: .paper, collections: ["Papers", "Distributed systems"]),
        Seed(title: "Notes on running Postgres for ten years", authors: "A database blog", kind: .article, collections: []),
        Seed(title: "Designing Data-Intensive Applications", authors: "Martin Kleppmann", kind: .book, collections: ["Distributed systems"]),
        Seed(title: "kubernetes-networking-internals.pdf", authors: "", kind: .pdf, collections: []),
        Seed(title: "Why the terminal still wins", authors: "A personal site", kind: .article, collections: ["For the train"]),
        Seed(title: "The Left Hand of Darkness", authors: "Ursula K. Le Guin", kind: .book, collections: ["Science fiction"]),
        Seed(title: "In Search of an Understandable Consensus Algorithm", authors: "Diego Ongaro, John Ousterhout", kind: .paper, collections: ["Papers", "Distributed systems"]),
        Seed(title: "What I learned writing a font renderer", authors: "A graphics blog", kind: .article, collections: []),
        Seed(title: "Piranesi", authors: "Susanna Clarke", kind: .book, collections: []),
        Seed(title: "Observability Engineering", authors: "Charity Majors, Liz Fong-Jones, George Miranda", kind: .book, collections: ["Distributed systems"]),
        Seed(title: "Dynamo: Amazon's Highly Available Key-value Store", authors: "DeCandia et al.", kind: .paper, collections: ["Papers"]),
        Seed(title: "The quiet craft of maintaining software", authors: "A newsletter", kind: .article, collections: ["For the train"]),
        Seed(title: "conference-schedule-2026.pdf", authors: "", kind: .pdf, collections: []),
        Seed(title: "Children of Time", authors: "Adrian Tchaikovsky", kind: .book, collections: ["Science fiction"]),
        Seed(title: "An opinionated guide to home networking", authors: "A homelab blog", kind: .article, collections: []),
        Seed(title: "Out of the Tar Pit", authors: "Ben Moseley, Peter Marks", kind: .paper, collections: ["Papers"]),
        Seed(title: "The Dispossessed", authors: "Ursula K. Le Guin", kind: .book, collections: ["Science fiction"]),
        Seed(title: "How e-ink displays work", authors: "A hardware blog", kind: .article, collections: ["For the train"]),
        Seed(title: "A Philosophy of Software Design", authors: "John Ousterhout", kind: .book, collections: []),
        Seed(title: "Scaling Memcache at Facebook", authors: "Nishtala et al.", kind: .paper, collections: []),
        Seed(title: "rental-agreement-signed.pdf", authors: "", kind: .pdf, collections: []),
        Seed(title: "Rust for people who ship Go", authors: "A programming blog", kind: .article, collections: []),
        Seed(title: "The Remains of the Day", authors: "Kazuo Ishiguro", kind: .book, collections: []),
    ]

    private static let inks: [String: Ink] = [
        "Papers": .cobalt, "Distributed systems": .lagoon, "Science fiction": .plum, "For the train": .saffron,
    ]

    static func load(into context: ModelContext) {
        remove(from: context)
        var collections: [String: ShelfCollection] = [:]
        let existing = (try? context.fetch(FetchDescriptor<ShelfCollection>())) ?? []
        for collection in existing { collections[collection.name] = collection }

        for (index, seed) in seeds.enumerated() {
            let item = LibraryItem(
                asin: "SAMPLE-\(index)", title: seed.title, authors: seed.authors, kind: seed.kind,
                acquiredAt: Date.now.addingTimeInterval(-Double(index) * 86_400 * 1.7 - 3_600),
                isSample: true
            )
            context.insert(item)
            for name in seed.collections {
                let collection = collections[name] ?? {
                    let created = ShelfCollection(name: name, ink: inks[name] ?? .slate)
                    context.insert(created)
                    collections[name] = created
                    return created
                }()
                item.collections.append(collection)
            }
        }
        try? context.save()
    }

    /// The sample collections, once nothing is left in them and they were never sent to Amazon.
    static func removeLeftoverCollections(from context: ModelContext) {
        let collections = (try? context.fetch(FetchDescriptor<ShelfCollection>())) ?? []
        for collection in collections where collection.remoteID == nil && inks[collection.name] != nil {
            if collection.items.allSatisfy(\.isSample) { context.delete(collection) }
        }
    }

    static func remove(from context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<LibraryItem>())) ?? []
        for item in items where item.isSample { context.delete(item) }
        removeLeftoverCollections(from: context)
        try? context.save()
    }
}
