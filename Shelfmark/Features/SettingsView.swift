import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AmazonAccount.self) private var account
    @Environment(\.modelContext) private var context
    @Query private var items: [LibraryItem]
    @State private var webPurpose: WebPurpose?
    @State private var confirmsSignOut = false
    @AppStorage(Classifier.suggestsKey) private var suggestsCollections = true
    @AppStorage(Classifier.labelsKey) private var labelsKinds = true

    private enum WebPurpose: String, Identifiable {
        case signIn, browse
        var id: String { rawValue }
    }

    private var hasSamples: Bool { items.contains { $0.isSample } }

    var body: some View {
        @Bindable var account = account
        Form {
            Section {
                if account.isSignedIn {
                    LabeledContent("Status") { statusText }
                    Button("Sync now", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await account.sync(into: context) }
                    }
                    .disabled(account.isSyncing)
                    Button("Sign out", role: .destructive) { confirmsSignOut = true }
                } else {
                    Picker("Amazon store", selection: $account.region) {
                        ForEach(AmazonRegion.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Button("Sign in to Amazon") { webPurpose = .signIn }
                }
            } header: {
                Text("Amazon account")
            } footer: {
                Text("You sign in on Amazon's own page. Shelfmark never sees your password, and your library stays on this device.")
            }

            Section {
                Toggle("Send changes to my Kindle", isOn: $account.sendsCollectionChanges)
                    .disabled(!account.isSignedIn)
            } header: {
                Text("Collections on your Kindle")
            } footer: {
                Text("Collections from your Kindle account always appear here. With this on, collections you create, rename, delete or fill in Shelfmark are changed on your Amazon account too, a few seconds after each change. Off, your changes stay in the app.")
            }

            Section {
                Toggle("Suggest a collection", isOn: $suggestsCollections)
                Toggle("Label kinds automatically", isOn: $labelsKinds)
                NavigationLink("Kinds") { KindsView() }
                NavigationLink("Check suggestions") { SuggestionCheckView() }
            } header: {
                Text("Sorting")
            } footer: {
                switch Classifier.shared.availability {
                case .ready:
                    Text("Apple Intelligence works on this device to suggest a collection when you sort new items, and to tell books, articles, papers and your own kinds apart. Nothing is sent anywhere.")
                case .switchedOff:
                    Text("Turn on Apple Intelligence in the Settings app to get collection suggestions and automatic kinds. Everything is worked out on this device.")
                case .preparing:
                    Text("Apple Intelligence is still getting ready on this device. Suggestions and automatic kinds start once it has finished.")
                case .unsupported:
                    Text("Collection suggestions and automatic kinds need a device with Apple Intelligence. Without it, documents are labelled by simple rules on their titles.")
                }
            }

            Section("Troubleshooting") {
                Button("Open Amazon's content page") { webPurpose = .browse }
                    .disabled(!account.isSignedIn)
                NavigationLink("Recorded requests") { RequestLogView() }
            }

            Section("Sample library") {
                if hasSamples {
                    Button("Remove sample library", role: .destructive) {
                        withAnimation { SampleLibrary.remove(from: context) }
                    }
                } else {
                    Button("Load sample library") {
                        withAnimation { SampleLibrary.load(into: context) }
                    }
                }
            }
        }
        .navigationTitle("Settings")
        .sheet(item: $webPurpose) { purpose in
            AmazonWebSheet(purpose: purpose == .signIn ? .signIn : .browse)
        }
        .confirmationDialog("Sign out of Amazon?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await account.signOut() } }
        } message: {
            Text("Your library and collections stay in Shelfmark until you sync with another account.")
        }
    }

    @ViewBuilder
    private var statusText: some View {
        switch account.status {
        case .syncing(let step): Text(step)
        case .failed(let message): Text(message).foregroundStyle(.red)
        default:
            if let lastSync = account.lastSync {
                Text("Synced \(lastSync.formatted(.relative(presentation: .named)))")
            } else {
                Text("Signed in")
            }
        }
    }
}

struct RequestLogView: View {
    @Environment(AmazonAccount.self) private var account

    var body: some View {
        let log = account.requestLog
        List(log.entries) { entry in
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.activity).font(.subheadline.weight(.semibold))
                Text(entry.path).font(.caption).foregroundStyle(.secondary)
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                        .textSelection(.enabled)
                }
            }
            .padding(.vertical, 2)
        }
        .overlay {
            if log.entries.isEmpty {
                ContentUnavailableView(
                    "Nothing recorded yet", systemImage: "waveform",
                    description: Text("Open Amazon's content page from Settings and use it. Each content request the page sends appears here, with tokens removed.")
                )
            }
        }
        .navigationTitle("Recorded requests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !log.entries.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: log.exportText)
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Clear", systemImage: "trash", role: .destructive) { log.clear() }
                }
            }
        }
    }
}
