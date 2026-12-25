#if DEBUG
import Foundation
import SwiftData

/// Development aid, started with the `-writeTest 1` launch argument: exercises
/// every collection write against the signed-in account using one throwaway
/// collection, and writes what Amazon reported after each step to a log file.
enum WriteTest {
    static func run(account: AmazonAccount, context: ModelContext) async {
        var lines: [String] = []
        func log(_ line: String) {
            lines.append(line)
            try? lines.joined(separator: "\n").write(to: URL.documentsDirectory.appending(path: "writetest.log"), atomically: true, encoding: .utf8)
        }
        func sync() async -> Bool {
            while account.isSyncing { try? await Task.sleep(for: .milliseconds(300)) }
            await account.sync(into: context)
            if case .failed(let message) = account.status {
                log("  sync failed: \(message)")
                return false
            }
            return true
        }
        func find(_ name: String) -> ShelfCollection? {
            ((try? context.fetch(FetchDescriptor<ShelfCollection>())) ?? []).first { $0.name == name && !$0.isDeleted }
        }
        /// Syncs up to three times until Amazon's own answer matches.
        func confirm(_ step: String, _ check: () -> Bool) async -> Bool {
            // The first sync sends the change; the app keeps its own state for it. Later
            // syncs send nothing, so a pass there is Amazon's own list agreeing.
            for attempt in 1...4 {
                guard await sync() else { break }
                if attempt > 1, check() {
                    log("PASS \(step) (confirmed by Amazon on sync \(attempt))")
                    return true
                }
                try? await Task.sleep(for: .seconds(5))
            }
            log("FAIL \(step)")
            return false
        }

        let wasOn = account.sendsCollectionChanges
        account.sendsCollectionChanges = true
        defer { account.sendsCollectionChanges = wasOn }
        let first = "Shelfmark test", second = "Shelfmark test renamed"
        guard find(first) == nil, find(second) == nil else { return log("ABORT a test collection already exists") }
        let all = (try? context.fetch(FetchDescriptor<LibraryItem>(sortBy: [SortDescriptor(\.acquiredAt)]))) ?? []
        guard let document = all.first(where: { $0.amazonCategory == "KindlePDoc" }) else { return log("ABORT no document to test with") }
        let before = Set(document.collections.compactMap(\.remoteID))

        Library.createCollection(named: first, in: context)
        guard await confirm("create", { find(first)?.remoteID != nil && find(first)?.syncedName == first }),
              let collection = find(first), let remoteID = collection.remoteID else { return }

        Library.setMembership([document], in: collection, member: true)
        let added = await confirm("add item", { collection.syncedASINs.contains(document.asin) })

        Library.rename(collection, to: second, ink: collection.ink)
        _ = await confirm("rename", { collection.syncedName == second && collection.name == second })

        if added {
            Library.setMembership([document], in: collection, member: false)
            _ = await confirm("remove item", { !collection.syncedASINs.contains(document.asin) && !document.isIn(collection) })
        }

        Library.delete(collection, in: context)
        _ = await confirm("delete", {
            let remaining = (try? context.fetch(FetchDescriptor<ShelfCollection>())) ?? []
            return !remaining.contains { $0.remoteID == remoteID && !$0.isDeleted }
        })
        let after = Set(document.collections.compactMap(\.remoteID))
        log(after == before ? "PASS test document is back in its original collections" : "FAIL test document's collections changed")
        log("DONE")
    }
}
#endif
