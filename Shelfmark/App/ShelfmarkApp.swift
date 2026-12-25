import SwiftData
import SwiftUI

@main
struct ShelfmarkApp: App {
    @State private var account = AmazonAccount()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(account)
        }
        .modelContainer(for: [LibraryItem.self, ShelfCollection.self])
    }
}

struct RootView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.modelContext) private var context
    @Environment(AmazonAccount.self) private var account
    @State private var showsSignIn = false

    var body: some View {
        Group {
            if sizeClass == .regular {
                SplitRoot()
            } else {
                TabRoot()
            }
        }
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-sampleLibrary") {
                SampleLibrary.load(into: context)
            }
            #endif
            if account.isSignedIn { await account.sync(into: context) }
            await Classifier.shared.labelKinds(in: context)
            #if DEBUG
            if UserDefaults.standard.string(forKey: "probe") == "scripts" { await account.dumpPageScripts() }
            if let name = UserDefaults.standard.string(forKey: "addKind") {
                // Adds a kind from the launch arguments, to test kinds without typing.
                Kinds.shared.save(Kind(id: "test-\(name)", name: name, plural: name + "s", symbol: "envelope", style: .pdf, hint: ""))
            }
            if let name = UserDefaults.standard.string(forKey: "removeKind") { Kinds.shared.remove(id: "test-\(name)") }
            if UserDefaults.standard.bool(forKey: "writeTest") { await WriteTest.run(account: account, context: context) }
            if let name = UserDefaults.standard.string(forKey: "deleteLocalCollection") {
                // Clears a collection made while testing that was never sent to Amazon.
                let all = (try? context.fetch(FetchDescriptor<ShelfCollection>())) ?? []
                for collection in all where collection.name == name && collection.remoteID == nil { context.delete(collection) }
                try? context.save()
            }
            #endif
        }
        .task {
            // Collection changes are sent a few seconds after the last one, so a run of taps is one sync.
            var pending: Task<Void, Never>?
            for await _ in NotificationCenter.default.notifications(named: Library.didChange).map({ _ in () }) {
                guard account.sendsCollectionChanges, account.isSignedIn else { continue }
                pending?.cancel()
                pending = Task {
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    await account.sync(into: context)
                }
            }
        }
        .onChange(of: account.status) { old, status in
            if status == .needsSignIn { showsSignIn = true }
            // New items arrive with a sync; give them a kind once it is done.
            if case .syncing = old, status == .idle {
                Task { await Classifier.shared.labelKinds(in: context) }
            }
        }
        .sheet(isPresented: $showsSignIn) {
            AmazonWebSheet(purpose: .signIn)
        }
    }
}

/// iPhone: three tabs.
struct TabRoot: View {
    @State private var tab = UserDefaults.standard.string(forKey: "tab") ?? "library"

    var body: some View {
        TabView(selection: $tab) {
            Tab("Library", systemImage: "books.vertical", value: "library") {
                NavigationStack {
                    LibraryView(shelf: .all)
                }
            }
            Tab("Collections", systemImage: "square.stack", value: "collections") {
                NavigationStack {
                    CollectionsView()
                }
            }
            Tab("Settings", systemImage: "gearshape", value: "settings") {
                NavigationStack {
                    SettingsView()
                }
            }
        }
    }
}

/// iPad: the sidebar stays on screen so collections are always there to drop onto.
struct SplitRoot: View {
    @State private var shelf: Shelf? = .all
    @State private var showsSettings = false

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $shelf, showsSettings: $showsSettings)
        } detail: {
            NavigationStack {
                LibraryView(shelf: shelf ?? .all)
                    .id(shelf)
            }
        }
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsSettings = false }
                        }
                    }
            }
        }
    }
}
