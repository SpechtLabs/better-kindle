import Foundation
import SwiftData
import SwiftUI
import WebKit

nonisolated enum AmazonRegion: String, CaseIterable, Identifiable, Sendable {
    case com = "amazon.com"
    case de = "amazon.de"
    case uk = "amazon.co.uk"
    case fr = "amazon.fr"
    case it = "amazon.it"
    case es = "amazon.es"
    case ca = "amazon.ca"
    case jp = "amazon.co.jp"
    case au = "amazon.com.au"

    var id: String { rawValue }

    /// The "Manage Your Content and Devices" page. Its scripts hold the token
    /// every content request needs, so each sync starts by loading it.
    func contentURL(_ list: String = "booksAll") -> URL {
        URL(string: "https://www.\(rawValue)/hz/mycd/digital-console/contentlist/\(list)/dateDsc/")!
    }

    static var suggested: AmazonRegion {
        switch Locale.current.region?.identifier {
        case "DE", "AT", "CH": .de
        case "GB", "IE": .uk
        case "FR": .fr
        case "IT": .it
        case "ES": .es
        case "CA": .ca
        case "JP": .jp
        case "AU", "NZ": .au
        default: .com
        }
    }
}

nonisolated struct SyncError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The signed-in Amazon session. There is no public API for a Kindle library,
/// so this keeps a web view signed in to Amazon's own content page and asks
/// that page's backend for the library, the same way the page itself does.
@Observable
final class AmazonAccount {
    enum Status: Equatable {
        case signedOut
        case needsSignIn
        case idle
        case syncing(String)
        case failed(String)
    }

    private(set) var status: Status
    private(set) var lastSync: Date?
    var region: AmazonRegion {
        didSet { UserDefaults.standard.set(region.rawValue, forKey: "amazon.region") }
    }

    let requestLog = RequestLog()
    @ObservationIgnored private(set) lazy var webView: WKWebView = makeWebView()

    private var hasSignedIn: Bool {
        get { UserDefaults.standard.bool(forKey: "amazon.signedIn") }
        set { UserDefaults.standard.set(newValue, forKey: "amazon.signedIn") }
    }

    init() {
        let stored = UserDefaults.standard.string(forKey: "amazon.region").flatMap(AmazonRegion.init(rawValue:))
        region = stored ?? .suggested
        lastSync = UserDefaults.standard.object(forKey: "amazon.lastSync") as? Date
        status = UserDefaults.standard.bool(forKey: "amazon.signedIn") ? .idle : .signedOut
    }

    var isSignedIn: Bool { status != .signedOut && status != .needsSignIn }

    /// Whether collection changes made in the app are sent to the Kindle account.
    var sendsCollectionChanges: Bool {
        get {
            access(keyPath: \.sendsCollectionChanges)
            return UserDefaults.standard.bool(forKey: "amazon.sendCollectionChanges")
        }
        set {
            withMutation(keyPath: \.sendsCollectionChanges) {
                UserDefaults.standard.set(newValue, forKey: "amazon.sendCollectionChanges")
            }
        }
    }

    var isSyncing: Bool {
        if case .syncing = status { return true }
        return false
    }

    // MARK: Web view

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController.add(requestLog, name: "shelfmark")
        configuration.userContentController.addUserScript(
            WKUserScript(source: RequestLog.hookScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1180, height: 820), configuration: configuration)
        // The content page only exists on the desktop site.
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        webView.allowsBackForwardNavigationGestures = true
        return webView
    }

    private enum Landing { case ready(csrf: String), signIn, timedOut }

    func loadContentPage(_ list: String = "booksAll") {
        webView.load(URLRequest(url: region.contentURL(list)))
    }

    /// Where the web view currently is: on the content page with a usable
    /// token, on a sign-in page, or neither.
    private func currentLanding() async -> Landing? {
        guard !webView.isLoading, let url = webView.url else { return nil }
        if url.path.contains("/ap/") { return .signIn }
        guard url.path.contains("/hz/mycd") else { return nil }
        let token = try? await webView.evaluateJavaScript("typeof window.csrfToken === 'string' ? window.csrfToken : ''") as? String
        if let token, !token.isEmpty { return .ready(csrf: token) }
        return nil
    }

    private func settle(seconds: Double = 30) async -> Landing {
        let deadline = Date.now.addingTimeInterval(seconds)
        while Date.now < deadline {
            try? await Task.sleep(for: .milliseconds(350))
            if let landing = await currentLanding() { return landing }
        }
        return .timedOut
    }

    /// Polled by the sign-in sheet; true once Amazon has let us through.
    func checkSignedIn() async -> Bool {
        if case .ready = await currentLanding() {
            hasSignedIn = true
            if status == .signedOut || status == .needsSignIn { status = .idle }
            return true
        }
        return false
    }

    func signOut() async {
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: records)
        hasSignedIn = false
        status = .signedOut
    }

    // MARK: Sync

    func sync(into context: ModelContext) async {
        guard !isSyncing else { return }
        status = .syncing("Opening Amazon")
        loadContentPage()
        switch await settle() {
        case .signIn:
            hasSignedIn = false
            status = .needsSignIn
        case .timedOut:
            status = .failed("Amazon's content page didn't load. Check the connection and sync again.")
        case .ready(let csrf):
            hasSignedIn = true
            do {
                var sent = SentChanges()
                if sendsCollectionChanges {
                    status = .syncing("Sending collection changes")
                    sent = try await push(csrf: csrf, context: context)
                }
                status = .syncing("Reading collections")
                let collections = try await fetchCollections(csrf: csrf)
                status = .syncing("Reading books")
                let books = try await fetchAll(.books, csrf: csrf)
                status = .syncing("Reading documents")
                let documents = try await fetchAll(.documents, csrf: csrf)
                merge(books: books, documents: documents, collections: collections, sent: sent, into: context)
                lastSync = .now
                UserDefaults.standard.set(lastSync, forKey: "amazon.lastSync")
                status = .idle
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: Deleting

    /// Only documents the reader sent to their Kindle can be deleted here.
    /// Deleting a book for good would throw away a purchase.
    static func canDelete(_ item: LibraryItem) -> Bool {
        item.isSample || item.amazonCategory == "KindlePDoc"
    }

    /// Deletes documents from the Amazon account, and from this library once
    /// Amazon confirms each one. Returns what went wrong, or nil.
    func delete(_ items: [LibraryItem], in context: ModelContext) async -> String? {
        // Sample items only exist here.
        for item in items where item.isSample { context.delete(item) }
        let documents = items.filter { !$0.isSample && $0.amazonCategory == "KindlePDoc" }
        guard !documents.isEmpty else {
            try? context.save()
            return nil
        }
        guard isSignedIn else { return "Sign in to Amazon in Settings first." }
        guard !isSyncing else { return "Shelfmark is syncing. Try again in a moment." }

        status = .syncing("Deleting from your Kindle library")
        loadContentPage()
        switch await settle() {
        case .signIn:
            hasSignedIn = false
            status = .needsSignIn
            return "Amazon wants you to sign in again."
        case .timedOut:
            status = .idle
            return "Amazon’s content page didn’t load. Check the connection and try again."
        case .ready(let csrf):
            do {
                // The same request Amazon's own "Delete permanently" sends.
                var details: [String: Any] = [:]
                for item in documents { details[item.asin] = ["category": "KindlePDoc"] }
                let result = try await activity("DeleteContent", ["asinDetails": details], csrf: csrf)
                let confirmed = result["resultMap"] as? [String: Any] ?? [:]
                var missed = 0
                for item in documents {
                    let answer = confirmed[item.asin]
                    guard let answer, !(answer is NSNull), (answer as? Bool) != false else {
                        missed += 1
                        continue
                    }
                    // So the next sync doesn't try to take it out of its collections again.
                    for collection in item.collections { collection.syncedASINs.removeAll { $0 == item.asin } }
                    context.delete(item)
                }
                try? context.save()
                status = .idle
                return missed == 0 ? nil : "Amazon didn’t confirm ^[\(missed) document](inflect: true). Sync to see what is still there."
            } catch {
                status = .idle
                return error.localizedDescription
            }
        }
    }

    private enum ContentList {
        case books, documents

        func input(start: Int, batch: Int) -> [String: Any] {
            var input: [String: Any] = [
                "itemStatusList": ["Active"],
                "showSharedContent": true,
                "surfaceType": "LargeDesktop",
                "fetchCriteria": [
                    "sortOrder": "DESCENDING",
                    "sortIndex": "DATE",
                    "startIndex": start,
                    "batchSize": batch,
                    "totalContentCount": -1,
                ],
            ]
            switch self {
            case .books:
                input["contentType"] = "Ebook"
                input["contentCategoryReference"] = "booksAll"
                input["excludeExpiredItemsFor"] = [
                    "KOLL", "Purchase", "Pottermore", "FreeTrial", "DeviceRegistration",
                    "KindleUnlimited", "Sample", "Prime", "ComicsUnlimited", "Comixology",
                ]
                input["originTypes"] = [
                    "Purchase", "PublicLibraryLending", "PersonalLending", "ComicsUnlimited", "KOLL",
                    "RFFLending", "Pottermore", "Prime", "Rental", "DeviceRegistration", "FreeTrial",
                    "KindleUnlimited", "Comixology",
                ]
            case .documents:
                input["contentType"] = "KindlePDoc"
                input["contentCategoryReference"] = "pdocs"
            }
            return input
        }
    }

    private struct RemoteItem {
        let asin: String
        let title: String
        let authors: String
        let cover: String?
        let acquiredAt: Date?
        let isRead: Bool
        let category: String?
        let collectionIDs: [String]
    }

    private struct RemoteCollection {
        let id: String
        let name: String
        let locale: String?
    }

    // MARK: Collections

    private static let activityScript = """
        const body = new URLSearchParams();
        body.set('data', data);
        body.set('csrfToken', csrf);
        body.set('clientId', 'MYCD_WebService');
        const response = await fetch('/hz/mycd/ajax', {
            method: 'POST',
            headers: { 'content-type': 'application/x-www-form-urlencoded' },
            body: body.toString(),
            credentials: 'include'
        });
        return JSON.stringify({ status: response.status, text: await response.text() });
        """

    /// One request to the endpoint Amazon's page uses for collections.
    private func activity(_ name: String, _ input: [String: Any], csrf: String) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: ["param": [name: input]])
        let raw = try await webView.callAsyncJavaScript(
            Self.activityScript,
            arguments: ["data": String(decoding: data, as: UTF8.self), "csrf": csrf],
            in: nil,
            contentWorld: .defaultClient
        ) as? String
        guard let raw,
              let envelope = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let text = envelope["text"] as? String,
              let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { throw SyncError(message: "Amazon didn't answer the \(name) request.") }
        guard let result = json[name] as? [String: Any] else {
            let detail = (json["error"] as? String) ?? "no result"
            throw SyncError(message: "Amazon refused the \(name) request: \(detail)")
        }
        if let success = result["success"] as? Bool, !success {
            throw SyncError(message: "Amazon reported that \(name) failed.")
        }
        return result
    }

    private func fetchCollections(csrf: String) async throws -> [RemoteCollection] {
        var result: [RemoteCollection] = []
        while result.count < 5_000 {
            let page = try await activity("GetCollections", [
                "startIndex": result.count, "batchSize": 50, "sortOrder": "DESCENDING", "sortIndex": "MODIFIED_DATE",
            ], csrf: csrf)
            let items = page["items"] as? [[String: Any]] ?? []
            result += items.compactMap { item in
                guard let id = item["collectionId"] as? String, let name = item["name"] as? String else { return nil }
                return RemoteCollection(id: id, name: name.decodingHTMLEntities, locale: item["locale"] as? String)
            }
            let total = page["numberOfItems"] as? Int ?? 0
            if items.isEmpty || result.count >= total { break }
        }
        return result
    }

    /// Sends what changed in the app since the last sync: deleted, new and
    /// renamed collections, then items added to or removed from each.
    @discardableResult
    private func push(csrf: String, context: ModelContext) async throws -> SentChanges {
        var sent = SentChanges()
        let defaults = UserDefaults.standard
        var deletes = defaults.stringArray(forKey: Library.pendingDeletesKey) ?? []
        while let id = deletes.first {
            _ = try await activity("DeleteCollections", ["collectionList": [["collectionId": id]]], csrf: csrf)
            deletes.removeFirst()
            defaults.set(deletes, forKey: Library.pendingDeletesKey)
            sent.deleted.insert(id)
        }

        // Every item's type, including items that were just taken out of a collection.
        let library = (try? context.fetch(FetchDescriptor<LibraryItem>())) ?? []
        let categories = Dictionary(library.map { ($0.asin, $0.amazonCategory ?? "KindleEBook") }, uniquingKeysWith: { first, _ in first })

        let collections = (try? context.fetch(FetchDescriptor<ShelfCollection>())) ?? []
        for collection in collections {
            let members = collection.items.filter { !$0.isSample }
            if collection.remoteID == nil {
                // A collection holding only sample items is never created on the account.
                if members.isEmpty, !collection.items.isEmpty { continue }
                let created = try await activity("CreateCollection", ["collectionName": collection.name], csrf: csrf)
                guard let item = created["newCollectionItem"] as? [String: Any], let id = item["collectionId"] as? String else {
                    throw SyncError(message: "Amazon created “\(collection.name)” but didn't say under which id.")
                }
                collection.remoteID = id
                collection.remoteLocale = item["locale"] as? String
                collection.syncedName = collection.name
                collection.syncedASINs = []
                sent.changed.insert(id)
            } else if let id = collection.remoteID, let synced = collection.syncedName, synced != collection.name {
                var input: [String: Any] = ["collectionId": id, "newCollectionName": collection.name]
                if let locale = collection.remoteLocale { input["locale"] = locale }
                _ = try await activity("EditCollection", input, csrf: csrf)
                collection.syncedName = collection.name
                sent.changed.insert(id)
            }
            guard let id = collection.remoteID else { continue }

            let synced = Set(collection.syncedASINs)
            let current = Set(members.map(\.asin))
            func send(_ name: String, _ asins: [String]) async throws {
                for start in stride(from: 0, to: asins.count, by: 25) {
                    let chunk = Array(asins[start..<min(start + 25, asins.count)])
                    let result = try await activity(name, [
                        "collectionList": [["collectionId": id]],
                        "contentList": chunk.map { ["asin": $0] },
                        "categoryList": chunk.map { ["category": categories[$0] ?? "KindleEBook"] },
                    ], csrf: csrf)
                    if let removal = result["removeContentsFromCollectionItem"] as? [String: Any],
                       let status = removal["removeContentsStatus"] as? String, status != "REMOVE_CONTENT_SUCCEEDED" {
                        throw SyncError(message: "Amazon didn't remove the items from “\(collection.name)” (\(status)).")
                    }
                }
                sent.changed.insert(id)
            }
            let added = current.subtracting(synced).sorted()
            if !added.isEmpty {
                try await send("AddContentToCollection", added)
                collection.syncedASINs = Array(synced.union(added))
            }
            let removed = synced.subtracting(current).sorted()
            if !removed.isEmpty {
                try await send("RemoveContentsFromCollection", removed)
                collection.syncedASINs = Array(Set(collection.syncedASINs).subtracting(removed))
            }
            try? context.save()
        }
        return sent
    }

    /// What a sync just sent. Amazon's lists take a few seconds to reflect a
    /// change, so for these collections the app's own state is kept as it is.
    private struct SentChanges {
        var changed: Set<String> = []
        var deleted: Set<String> = []
    }

    private static let fetchScript = """
        const body = new URLSearchParams();
        body.set('activity', 'GetContentOwnershipData');
        body.set('activityInput', input);
        body.set('clientId', 'MYCD_WebService');
        body.set('csrfToken', csrf);
        const response = await fetch('/hz/mycd/digital-console/ajax', {
            method: 'POST',
            headers: { 'content-type': 'application/x-www-form-urlencoded' },
            body: body.toString(),
            credentials: 'include'
        });
        return JSON.stringify({ status: response.status, text: await response.text() });
        """

    private func fetchAll(_ list: ContentList, csrf: String) async throws -> [RemoteItem] {
        var result: [RemoteItem] = []
        let batch = 100
        var start = 0
        while start < 20_000 {
            let inputData = try JSONSerialization.data(withJSONObject: list.input(start: start, batch: batch))
            // Runs in our own script world, so the request log only ever
            // contains what the Amazon page itself sends.
            let raw = try await webView.callAsyncJavaScript(
                Self.fetchScript,
                arguments: ["input": String(decoding: inputData, as: UTF8.self), "csrf": csrf],
                in: nil,
                contentWorld: .defaultClient
            ) as? String

            guard let raw,
                  let envelope = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  let text = envelope["text"] as? String
            else { throw SyncError(message: "Amazon returned nothing readable.") }

            guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                let status = envelope["status"] as? Int ?? 0
                throw SyncError(message: "Amazon answered with something other than a library (HTTP \(status)). Signing in again usually fixes this.")
            }
            let payload = json["GetContentOwnershipData"] as? [String: Any]
                ?? json["OwnershipData"] as? [String: Any]
                ?? json
            guard let items = payload["items"] as? [[String: Any]] else {
                let detail = (json["error"] as? String) ?? (payload["error"] as? String) ?? String(text.prefix(160))
                throw SyncError(message: "Amazon didn't return a list of items: \(detail)")
            }
            #if DEBUG
            if start == 0, UserDefaults.standard.string(forKey: "probe") == "item", let first = items.first,
               let data = try? JSONSerialization.data(withJSONObject: first, options: [.prettyPrinted, .sortedKeys]) {
                // Saves one raw item, to see which fields Amazon sends.
                let folder = URL.documentsDirectory.appending(path: "probe")
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? data.write(to: folder.appending(path: "item-\(first["category"] as? String ?? "unknown").json"))
            }
            #endif
            result += items.compactMap(Self.parse)
            let hasMore = payload["hasMoreItems"] as? Bool ?? (items.count == batch)
            if items.isEmpty || !hasMore { break }
            start += items.count
            try await Task.sleep(for: .milliseconds(300))
        }
        return result
    }

    private static func parse(_ raw: [String: Any]) -> RemoteItem? {
        guard let asin = raw["asin"] as? String, let title = raw["title"] as? String else { return nil }
        var authors = ""
        if let string = raw["authors"] as? String ?? raw["author"] as? String {
            authors = string
        } else if let list = raw["authors"] as? [String] {
            authors = list.joined(separator: ", ")
        }
        var acquired: Date?
        if let milliseconds = raw["acquiredTime"] as? Double {
            acquired = Date(timeIntervalSince1970: milliseconds / 1000)
        } else if let string = raw["acquiredDate"] as? String {
            acquired = acquiredFormats.lazy.compactMap { $0.date(from: string) }.first
        }
        return RemoteItem(
            asin: asin,
            title: title.decodingHTMLEntities,
            authors: authors.decodingHTMLEntities.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:")),
            cover: (raw["productImage"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            acquiredAt: acquired,
            isRead: (raw["readStatus"] as? String) == "READ",
            category: raw["category"] as? String,
            collectionIDs: (raw["collectionList"] as? [[String: Any]] ?? []).compactMap { $0["collectionId"] as? String }
        )
    }

    private static let acquiredFormats: [DateFormatter] = ["MMMM d, yyyy", "d MMMM yyyy", "d. MMMM yyyy", "yyyy-MM-dd"].map {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = $0
        return formatter
    }

    private func merge(books: [RemoteItem], documents: [RemoteItem], collections: [RemoteCollection], sent: SentChanges, into context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<LibraryItem>())) ?? []
        var byASIN = Dictionary(existing.map { ($0.asin, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()

        func apply(_ remote: [RemoteItem], isDocument: Bool) {
            for (index, item) in remote.enumerated() {
                seen.insert(item.asin)
                // Amazon lists newest first, so the position stands in for a missing date.
                let date = item.acquiredAt ?? Date.now.addingTimeInterval(-Double(index) * 60)
                if let local = byASIN[item.asin] {
                    local.title = item.title
                    local.authors = item.authors
                    local.coverURLString = item.cover
                    local.isRead = item.isRead
                    if let category = item.category { local.amazonCategory = category }
                    if item.acquiredAt != nil { local.acquiredAt = date }
                } else {
                    let local = LibraryItem(
                        asin: item.asin, title: item.title, authors: item.authors,
                        kind: ItemKind.infer(title: item.title, isDocument: isDocument),
                        coverURL: item.cover, acquiredAt: date, isRead: item.isRead
                    )
                    local.amazonCategory = item.category ?? (isDocument ? "KindlePDoc" : "KindleEBook")
                    context.insert(local)
                    byASIN[item.asin] = local
                }
            }
        }
        apply(books, isDocument: false)
        apply(documents, isDocument: true)

        // Anything Amazon no longer lists was deleted there. The sample library goes too.
        // An empty answer is far more likely a failed read than an emptied
        // account, so it never clears the library.
        guard !seen.isEmpty else { return }
        for item in existing where !seen.contains(item.asin) {
            byASIN[item.asin] = nil
            context.delete(item)
        }
        SampleLibrary.removeLeftoverCollections(from: context)

        // Collections. Amazon's list is taken over; a collection made here and
        // not sent yet is kept, and adopts Amazon's one of the same name.
        var remoteMembers: [String: Set<String>] = [:]
        for item in books + documents {
            for id in item.collectionIDs { remoteMembers[id, default: []].insert(item.asin) }
        }
        let locals = ((try? context.fetch(FetchDescriptor<ShelfCollection>())) ?? []).filter { !$0.isDeleted }
        let pendingDeletes = Set(UserDefaults.standard.stringArray(forKey: Library.pendingDeletesKey) ?? [])
        var byRemoteID = Dictionary(locals.compactMap { c in c.remoteID.map { ($0, c) } }, uniquingKeysWith: { first, _ in first })
        let remoteIDs = Set(collections.map(\.id))

        for local in locals {
            if let id = local.remoteID, !remoteIDs.contains(id), !sent.changed.contains(id) { context.delete(local) }
        }
        for (index, remote) in collections.enumerated()
        where !pendingDeletes.contains(remote.id) && !sent.deleted.contains(remote.id) && !sent.changed.contains(remote.id) {
            let local: ShelfCollection
            if let known = byRemoteID[remote.id] {
                local = known
                // Keep a rename made here that hasn't been sent yet.
                if local.syncedName == nil || local.syncedName == local.name { local.name = remote.name }
            } else if let sameName = locals.first(where: { $0.remoteID == nil && $0.name == remote.name }) {
                local = sameName
            } else {
                local = ShelfCollection(name: remote.name, ink: Ink.allCases[(locals.count + index) % Ink.allCases.count])
                context.insert(local)
            }
            local.remoteID = remote.id
            local.remoteLocale = remote.locale
            local.syncedName = remote.name
            byRemoteID[remote.id] = local

            // Amazon's members, plus additions and minus removals made here that haven't been sent.
            let remoteSet = remoteMembers[remote.id] ?? []
            let synced = Set(local.syncedASINs)
            let current = Set(local.items.map(\.asin))
            let wanted = remoteSet.union(current.subtracting(synced)).subtracting(synced.subtracting(current))
            for item in local.items where !wanted.contains(item.asin) {
                item.collections.removeAll { $0.id == local.id }
            }
            for asin in wanted.subtracting(current) {
                if let item = byASIN[asin] { item.collections.append(local) }
            }
            local.syncedASINs = Array(remoteSet)
        }
        try? context.save()
    }
}

nonisolated extension String {
    private static let namedEntities: [String: String] = [
        "&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " ",
        "&ndash;": "–", "&mdash;": "—", "&hellip;": "…", "&lsquo;": "‘", "&rsquo;": "’",
        "&ldquo;": "“", "&rdquo;": "”", "&laquo;": "«", "&raquo;": "»", "&bull;": "•", "&middot;": "·",
        "&auml;": "ä", "&ouml;": "ö", "&uuml;": "ü", "&Auml;": "Ä", "&Ouml;": "Ö", "&Uuml;": "Ü", "&szlig;": "ß",
        "&eacute;": "é", "&egrave;": "è", "&ecirc;": "ê", "&aacute;": "á", "&agrave;": "à", "&ccedil;": "ç",
        "&ntilde;": "ñ", "&oacute;": "ó", "&iacute;": "í", "&uacute;": "ú", "&copy;": "©", "&reg;": "®", "&trade;": "™",
    ]

    /// Amazon sends titles HTML-escaped, including numeric entities such as `&#263;`.
    var decodingHTMLEntities: String {
        guard contains("&") else { return self }
        var result = self
        for (entity, character) in Self.namedEntities {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        if let numeric = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") {
            let matches = numeric.matches(in: result, range: NSRange(result.startIndex..., in: result))
            for match in matches.reversed() {
                guard let whole = Range(match.range, in: result), let digits = Range(match.range(at: 1), in: result) else { continue }
                let text = result[digits]
                let value = text.hasPrefix("x") ? UInt32(text.dropFirst(), radix: 16) : UInt32(text)
                if let value, let scalar = Unicode.Scalar(value) {
                    result.replaceSubrange(whole, with: String(Character(scalar)))
                }
            }
        }
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }
}

#if DEBUG
extension AmazonAccount {
    /// Development aid: saves the public script files Amazon's content page
    /// loads, so the requests it makes can be read from them. No account data.
    func dumpPageScripts() async {
        let js = "JSON.stringify(Array.from(new Set(Array.from(document.scripts).map(s => s.src).concat(performance.getEntriesByType('resource').map(r => r.name)).filter(u => u && u.split('?')[0].endsWith('.js')))))"
        guard let raw = try? await webView.evaluateJavaScript(js) as? String,
              let urls = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)) else { return }
        let folder = URL.documentsDirectory.appending(path: "probe")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, string) in urls.enumerated() {
            guard let url = URL(string: string), let (data, _) = try? await URLSession.shared.data(from: url) else { continue }
            try? data.write(to: folder.appending(path: "\(index)-\(url.lastPathComponent)"))
        }
        try? urls.joined(separator: "\n").write(to: folder.appending(path: "urls.txt"), atomically: true, encoding: .utf8)
    }
}
#endif
