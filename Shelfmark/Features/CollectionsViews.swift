import SwiftData
import SwiftUI

/// iPad sidebar. Every collection row accepts dropped covers.
struct SidebarView: View {
    @Binding var selection: Shelf?
    @Binding var showsSettings: Bool

    @Environment(\.modelContext) private var context
    @Environment(AmazonAccount.self) private var account
    @Query(sort: \ShelfCollection.name) private var collections: [ShelfCollection]
    @Query private var items: [LibraryItem]
    @State private var editing: ShelfCollection?
    @State private var creating = false
    @State private var deleting: ShelfCollection?
    @State private var dropTarget: UUID?

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("Everything", systemImage: "books.vertical").tag(Shelf.all)
                Label("Unsorted", systemImage: "tray")
                    .badge(items.count { $0.collections.isEmpty })
                    .tag(Shelf.unsorted)
            }
            Section("Kinds") {
                ForEach(Kinds.shared.all) { kind in
                    Label(kind.plural, systemImage: kind.symbol)
                        .badge(items.count { $0.kindRaw == kind.id })
                        .tag(Shelf.kind(kind.id))
                }
            }
            Section("Collections") {
                ForEach(collections) { collection in
                    Label {
                        Text(collection.name)
                    } icon: {
                        Ribbon().fill(collection.ink.color).frame(width: 11, height: 20)
                    }
                    .badge(collection.items.count)
                    .tag(Shelf.collection(collection.id))
                    .listRowBackground(
                        dropTarget == collection.id
                            ? RoundedRectangle(cornerRadius: 10).fill(collection.ink.color.opacity(0.25)).padding(.horizontal, 8)
                            : nil
                    )
                    .dropDestination(for: String.self) { strings, _ in
                        let dropped = Library.items(matching: DragPayload.decode(strings), in: context)
                        guard !dropped.isEmpty else { return false }
                        Library.setMembership(dropped, in: collection, member: true)
                        return true
                    } isTargeted: { targeted in
                        dropTarget = targeted ? collection.id : (dropTarget == collection.id ? nil : dropTarget)
                    }
                    .contextMenu {
                        Button("Rename or recolor", systemImage: "pencil") { editing = collection }
                        Button("Delete collection", systemImage: "trash", role: .destructive) { deleting = collection }
                    }
                }
                Button("New collection", systemImage: "plus") { creating = true }
            }
        }
        .navigationTitle("Shelfmark")
        .sensoryFeedback(.impact(weight: .light), trigger: dropTarget)
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button { showsSettings = true } label: {
                    SyncStatusLabel()
                }
            }
        }
        .sheet(item: $editing) { CollectionEditor(collection: $0) }
        .sheet(isPresented: $creating) { CollectionEditor(collection: nil) }
        .deleteConfirmation(for: $deleting) { deleted in
            if selection == .collection(deleted.id) { selection = .all }
        }
    }
}

struct SyncStatusLabel: View {
    @Environment(AmazonAccount.self) private var account

    var body: some View {
        HStack(spacing: 8) {
            switch account.status {
            case .syncing(let step):
                ProgressView().controlSize(.small)
                Text(step)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Sync failed")
            case .signedOut, .needsSignIn:
                Image(systemName: "person.crop.circle.badge.plus")
                Text("Not signed in")
            case .idle:
                Image(systemName: "gearshape")
                if let lastSync = account.lastSync {
                    Text("Synced \(lastSync.formatted(.relative(presentation: .named)))")
                } else {
                    Text("Settings")
                }
            }
        }
        .font(.footnote)
    }
}

/// iPhone collections tab: each collection is a pile of its newest covers.
struct CollectionsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ShelfCollection.name) private var collections: [ShelfCollection]
    @Query private var items: [LibraryItem]
    @State private var editing: ShelfCollection?
    @State private var creating = false
    @State private var deleting: ShelfCollection?
    @State private var showsTriage = false

    private var unsortedCount: Int { items.count { $0.collections.isEmpty } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if unsortedCount > 0 {
                    NavigationLink(value: Shelf.unsorted) {
                        HStack(spacing: 14) {
                            Image(systemName: "tray.full")
                                .font(.title2)
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Unsorted").font(.headline)
                                Text("^[\(unsortedCount) item](inflect: true) not in a collection")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Button("Sort now") { showsTriage = true }
                                .buttonStyle(.borderedProminent)
                                .buttonBorderShape(.capsule)
                        }
                        .padding(16)
                        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 18, alignment: .top)], spacing: 28) {
                    ForEach(collections) { collection in
                        NavigationLink(value: Shelf.collection(collection.id)) {
                            CollectionTile(collection: collection)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Rename or recolor", systemImage: "pencil") { editing = collection }
                            Button("Delete collection", systemImage: "trash", role: .destructive) { deleting = collection }
                        }
                    }
                }
            }
            .padding(16)
        }
        .overlay {
            if collections.isEmpty, unsortedCount == 0 {
                ContentUnavailableView {
                    Label("No collections yet", systemImage: "square.stack")
                } description: {
                    Text("Collections group books and documents however you like. An item can be in several.")
                } actions: {
                    Button("New collection") { creating = true }.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Collections")
        .navigationDestination(for: Shelf.self) { LibraryView(shelf: $0) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New collection", systemImage: "plus") { creating = true }
            }
        }
        .sheet(item: $editing) { CollectionEditor(collection: $0) }
        .sheet(isPresented: $creating) { CollectionEditor(collection: nil) }
        .fullScreenCover(isPresented: $showsTriage) { TriageView() }
        .deleteConfirmation(for: $deleting) { _ in }
    }
}

struct CollectionTile: View {
    let collection: ShelfCollection

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StackView(items: collection.sortedItems, ink: collection.ink)
                .frame(maxWidth: .infinity)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Ribbon().fill(collection.ink.color).frame(width: 9, height: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(collection.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text("^[\(collection.items.count) item](inflect: true)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Create a collection, or rename and recolor one.
struct CollectionEditor: View {
    let collection: ShelfCollection?
    /// Called with the collection after it is created.
    var onCreate: (ShelfCollection) -> Void = { _ in }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var ink: Ink = .cobalt
    @FocusState private var nameFocused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit(save)
                }
                Section("Ink") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 12) {
                        ForEach(Ink.allCases) { option in
                            Button {
                                ink = option
                            } label: {
                                Circle()
                                    .fill(option.color)
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        if ink == option {
                                            Circle().strokeBorder(.background, lineWidth: 2).padding(3)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.label)
                            .accessibilityAddTraits(ink == option ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(collection == nil ? "New collection" : "Edit collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(collection == nil ? "Create" : "Save", action: save).disabled(trimmed.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            if let collection {
                name = collection.name
                ink = collection.ink
            } else {
                let count = (try? context.fetchCount(FetchDescriptor<ShelfCollection>())) ?? 0
                ink = Ink.allCases[(count + 5) % Ink.allCases.count]
            }
            nameFocused = true
        }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        if let collection {
            Library.rename(collection, to: trimmed, ink: ink)
        } else {
            onCreate(Library.createCollection(named: trimmed, ink: ink, in: context))
        }
        dismiss()
    }
}

/// File one or many items: tap collections on and off.
struct CollectionPickerSheet: View {
    let items: [LibraryItem]
    var onDone: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShelfCollection.name) private var collections: [ShelfCollection]
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                Button("New collection", systemImage: "plus") { creating = true }
                ForEach(collections) { collection in
                    let inCount = items.count { $0.isIn(collection) }
                    Button {
                        withAnimation(.snappy) {
                            Library.setMembership(items, in: collection, member: inCount < items.count)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Ribbon().fill(collection.ink.color).frame(width: 11, height: 20)
                            Text(collection.name).foregroundStyle(.primary)
                            Spacer()
                            if inCount == items.count {
                                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(collection.ink.color)
                            } else if inCount > 0 {
                                Text("\(inCount) of \(items.count)").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .sensoryFeedback(.selection, trigger: inCount)
                }
            }
            .navigationTitle(items.count == 1 ? "Add to collections" : "Add \(items.count) items to collections")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $creating) {
            CollectionEditor(collection: nil) { created in
                Library.setMembership(items, in: created, member: true)
            }
        }
    }
}

private struct DeleteConfirmation: ViewModifier {
    @Binding var collection: ShelfCollection?
    let afterDelete: (ShelfCollection) -> Void
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Delete “\(collection?.name ?? "")”?",
            isPresented: Binding(get: { collection != nil }, set: { if !$0 { collection = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete collection", role: .destructive) {
                if let collection {
                    afterDelete(collection)
                    Library.delete(collection, in: context)
                }
                collection = nil
            }
        } message: {
            Text("The books and documents in it stay in your library.")
        }
    }
}

extension View {
    func deleteConfirmation(for collection: Binding<ShelfCollection?>, afterDelete: @escaping (ShelfCollection) -> Void) -> some View {
        modifier(DeleteConfirmation(collection: collection, afterDelete: afterDelete))
    }
}
