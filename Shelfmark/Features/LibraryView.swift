import SwiftData
import SwiftUI

enum SortOrder: String, CaseIterable, Identifiable {
    case recent = "Newest first"
    case title = "Title"
    case author = "Author"

    var id: String { rawValue }
}

/// A shelf of covers: the whole library, one kind, the unsorted pile, or a collection.
struct LibraryView: View {
    let shelf: Shelf

    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(AmazonAccount.self) private var account
    @Query(sort: \LibraryItem.acquiredAt, order: .reverse) private var allItems: [LibraryItem]
    @Query(sort: \ShelfCollection.name) private var collections: [ShelfCollection]

    @AppStorage("library.sort") private var sort: SortOrder = .recent
    @AppStorage("library.asList") private var asList = false
    @State private var searchText = ""
    @State private var kindFilter: Kind?
    @State private var deleting: [LibraryItem] = []
    @State private var isSelecting = false
    @State private var selection: Set<String> = []
    @State private var detailItem: LibraryItem?
    @State private var pickerItems: [LibraryItem]?
    @State private var showsTriage = false
    @State private var showsSignIn = false
    @State private var editingCollection: ShelfCollection?
    @Namespace private var zoom

    private var collection: ShelfCollection? {
        if case .collection(let id) = shelf { return collections.first { $0.id == id } }
        return nil
    }

    private var title: String {
        switch shelf {
        case .all: "Library"
        case .unsorted: "Unsorted"
        case .kind(let id): Kinds.shared.kind(id: id).plural
        case .collection: collection?.name ?? "Collection"
        }
    }

    private var unsortedCount: Int { allItems.count { $0.collections.isEmpty } }

    private var visible: [LibraryItem] {
        var result = allItems.filter { item in
            switch shelf {
            case .all: true
            case .unsorted: item.collections.isEmpty
            case .kind(let id): item.kindRaw == id
            case .collection(let id): item.collections.contains { $0.id == id }
            }
        }
        if let kindFilter { result = result.filter { $0.kindRaw == kindFilter.id } }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            result = result.filter {
                $0.displayTitle.localizedCaseInsensitiveContains(query) || $0.authors.localizedCaseInsensitiveContains(query)
            }
        }
        switch sort {
        case .recent: break
        case .title: result.sort { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
        case .author: result.sort { $0.authors.localizedCaseInsensitiveCompare($1.authors) == .orderedAscending }
        }
        return result
    }

    var body: some View {
        let items = visible
        Group {
            if allItems.isEmpty {
                WelcomeView(showsSignIn: $showsSignIn)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // The filter bar stays put when a filter matches nothing,
                        // otherwise there is no way back out of it.
                        if shelf == .all { kindBar }
                        if shelf == .all, unsortedCount > 0, kindFilter == nil, searchText.isEmpty, !isSelecting {
                            unsortedBanner
                        }
                        if items.isEmpty {
                            emptyShelf
                                .frame(maxWidth: .infinity)
                                .padding(.top, 64)
                        } else if asList {
                            list(items)
                        } else {
                            grid(items)
                        }
                    }
                    .padding(.horizontal, sizeClass == .regular ? 28 : 16)
                    .padding(.bottom, 96)
                }
            }
        }
        .navigationTitle(isSelecting ? (selection.isEmpty ? "Select items" : "\(selection.count) selected") : title)
        .searchable(text: $searchText, prompt: "Title or author")
        .toolbar { toolbar(items) }
        .toolbarVisibility(isSelecting ? .hidden : .automatic, for: .tabBar)
        .animation(.snappy, value: isSelecting)
        .sheet(item: $detailItem) { item in
            ItemDetailView(item: item)
                .navigationTransition(.zoom(sourceID: item.asin, in: zoom))
        }
        .sheet(isPresented: Binding(get: { pickerItems != nil }, set: { if !$0 { pickerItems = nil } })) {
            CollectionPickerSheet(items: pickerItems ?? []) {
                isSelecting = false
                selection.removeAll()
            }
        }
        .sheet(item: $editingCollection) { CollectionEditor(collection: $0) }
        .deleteFromKindleDialog(items: $deleting) {
            isSelecting = false
            selection.removeAll()
        }
        .sheet(isPresented: $showsSignIn) { AmazonWebSheet(purpose: .signIn) }
        .fullScreenCover(isPresented: $showsTriage) { TriageView() }
        #if DEBUG
        .task {
            // Lets a screen be opened straight from the launch arguments, for screenshots.
            guard shelf == .all, let demo = UserDefaults.standard.string(forKey: "demo") else { return }
            try? await Task.sleep(for: .milliseconds(600))
            switch demo {
            case "triage": showsTriage = true
            case "detail": detailItem = allItems.dropFirst(3).first
            case "select":
                isSelecting = true
                selection = Set(allItems.prefix(5).dropFirst(1).map(\.asin))
            case "picker": pickerItems = Array(allItems.prefix(3))
            default: break
            }
        }
        #endif
    }

    // MARK: Pieces

    private var kindBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                kindButton(nil, label: "Everything")
                ForEach(Kinds.shared.all) { kind in
                    kindButton(kind, label: kind.plural)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func kindButton(_ kind: Kind?, label: String) -> some View {
        let isOn = kindFilter?.id == kind?.id
        return Button {
            withAnimation(.snappy) { kindFilter = kind }
        } label: {
            Text(label)
                .font(.subheadline.weight(isOn ? .semibold : .regular))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(isOn ? Color(.systemBackground) : .primary)
                .background(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var unsortedBanner: some View {
        HStack(spacing: 14) {
            // The ribbon hangs from the top edge, like one in a book.
            Ribbon()
                .fill(.tint)
                .frame(width: 14, height: 36)
                .frame(maxHeight: .infinity, alignment: .top)
            VStack(alignment: .leading, spacing: 2) {
                Text("^[\(unsortedCount) item](inflect: true) not in a collection")
                    .font(.subheadline.weight(.semibold))
                Text("Go through them one at a time.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 14)
            Spacer(minLength: 0)
            Button("Sort now") { showsTriage = true }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .fixedSize(horizontal: false, vertical: true)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 16))
    }

    private func grid(_ items: [LibraryItem]) -> some View {
        let minimum: CGFloat = sizeClass == .regular ? 124 : 100
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 18, alignment: .top)], spacing: 22) {
            ForEach(items, id: \.asin) { item in
                ItemCell(item: item, isSelecting: isSelecting, isSelected: selection.contains(item.asin))
                    .matchedTransitionSource(id: item.asin, in: zoom)
                    .modifier(interactions(for: item))
            }
        }
    }

    private func list(_ items: [LibraryItem]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(items, id: \.asin) { item in
                ItemRow(item: item, isSelecting: isSelecting, isSelected: selection.contains(item.asin))
                    .matchedTransitionSource(id: item.asin, in: zoom)
                    .modifier(interactions(for: item))
                Divider().padding(.leading, 66)
            }
        }
    }

    @ViewBuilder
    private var emptyShelf: some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else if shelf == .unsorted {
            ContentUnavailableView("Everything has a place", systemImage: "checkmark.circle",
                                   description: Text("New books and documents show up here until you file them."))
        } else if collection != nil {
            ContentUnavailableView("Nothing in this collection yet", systemImage: "square.stack",
                                   description: Text("Open the library, select what belongs here, and choose Add to collection."))
        } else if let kindFilter {
            ContentUnavailableView {
                Label("No \(kindFilter.plural.lowercased()) yet", systemImage: "books.vertical")
            } description: {
                Text("Nothing in your library is filed as \(kindFilter.plural.lowercased()).")
            } actions: {
                Button("Show everything") { withAnimation(.snappy) { self.kindFilter = nil } }
            }
        } else {
            ContentUnavailableView("Nothing here", systemImage: "books.vertical",
                                   description: Text("Nothing in your library matches this view."))
        }
    }

    private var chosenItems: [LibraryItem] {
        allItems.filter { selection.contains($0.asin) }
    }

    @ToolbarContentBuilder
    private func toolbar(_ items: [LibraryItem]) -> some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.count == items.count ? "Select none" : "Select all") {
                    selection = selection.count == items.count ? [] : Set(items.map(\.asin))
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    isSelecting = false
                    selection.removeAll()
                }
            }
            // The actions sit in the system bottom bar, so the glass and the
            // content fade under it are the system's own and stay readable.
            if let collection {
                ToolbarItem(placement: .bottomBar) {
                    Button("Remove", systemImage: "minus.circle", role: .destructive) {
                        withAnimation(.snappy) {
                            Library.setMembership(chosenItems, in: collection, member: false)
                            selection.removeAll()
                            isSelecting = false
                        }
                    }
                    .disabled(selection.isEmpty)
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Delete from Kindle", systemImage: "trash", role: .destructive) {
                    deleting = chosenItems
                }
                .disabled(!chosenItems.contains(where: AmazonAccount.canDelete))
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button {
                    pickerItems = chosenItems
                } label: {
                    Text("Add to collection")
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glassProminent)
                .disabled(selection.isEmpty)
            }
        } else if !allItems.isEmpty {
            // Two separate glass shapes: a text pill and a round menu button.
            // Without the spacer iOS merges them into one lopsided capsule.
            ToolbarItem(placement: .topBarTrailing) {
                Button("Select") { isSelecting = true }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Menu("View options", systemImage: "ellipsis") {
                    Picker("Sort by", selection: $sort) {
                        ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Show as", selection: $asList) {
                        Label("Covers", systemImage: "square.grid.2x2").tag(false)
                        Label("List", systemImage: "list.bullet").tag(true)
                    }
                    if let collection {
                        Divider()
                        Button("Rename or recolor", systemImage: "pencil") { editingCollection = collection }
                    }
                    if account.isSignedIn {
                        Divider()
                        Button("Sync with Amazon", systemImage: "arrow.triangle.2.circlepath") {
                            Task { await account.sync(into: context) }
                        }
                        .disabled(account.isSyncing)
                    }
                }
            }
        }
    }

    // MARK: Actions used by cells

    private func interactions(for item: LibraryItem) -> ItemInteractions {
        ItemInteractions(
            item: item,
            collections: collections,
            dragPayload: dragPayload(for: item),
            onTap: { tapped(item) },
            onNewCollection: { pick(for: item) },
            onSelect: { startSelecting(with: item) },
            onDelete: AmazonAccount.canDelete(item) ? { deleting = [item] } : nil
        )
    }

    fileprivate func tapped(_ item: LibraryItem) {
        if isSelecting {
            if selection.contains(item.asin) { selection.remove(item.asin) } else { selection.insert(item.asin) }
        } else {
            detailItem = item
        }
    }

    fileprivate func dragPayload(for item: LibraryItem) -> String {
        // Dragging one of several selected covers carries the whole selection.
        if isSelecting, selection.contains(item.asin) { return DragPayload.encode(Array(selection)) }
        return DragPayload.encode([item.asin])
    }

    fileprivate func startSelecting(with item: LibraryItem) {
        isSelecting = true
        selection.insert(item.asin)
    }

    fileprivate func pick(for item: LibraryItem) { pickerItems = [item] }

}

/// Tap, long-press menu and drag, shared by the cover and list layouts.
///
/// It is handed plain values and closures, not the library view itself: the
/// menu is built long after the view's body ran, and reading the view's own
/// state from there is not safe.
private struct ItemInteractions: ViewModifier {
    let item: LibraryItem
    let collections: [ShelfCollection]
    let dragPayload: String
    let onTap: () -> Void
    let onNewCollection: () -> Void
    let onSelect: () -> Void
    /// Nil for items that can't be deleted, such as books.
    let onDelete: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .onTapGesture(perform: onTap)
            .contextMenu {
                // Collections are right in the menu: filing something is two taps.
                Section("Collections") {
                    ForEach(collections) { collection in
                        let isMember = item.isIn(collection)
                        Button {
                            // Wait for the menu to close before the cover under it changes.
                            Task {
                                try? await Task.sleep(for: .milliseconds(350))
                                Library.setMembership([item], in: collection, member: !isMember)
                            }
                        } label: {
                            if isMember {
                                Label(collection.name, systemImage: "checkmark")
                            } else {
                                Text(collection.name)
                            }
                        }
                    }
                    Button("New collection", systemImage: "plus", action: onNewCollection)
                }
                Button("Select", systemImage: "checkmark.circle", action: onSelect)
                if let onDelete {
                    Button("Delete from Kindle…", systemImage: "trash", role: .destructive, action: onDelete)
                }
            } preview: {
                // Its own small view, so the menu never has to lift the live grid cell.
                CoverView(item: item)
                    .frame(width: 200)
                    .padding(12)
            }
            .draggable(dragPayload) {
                CoverView(item: item).frame(width: 90)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
    }
}

struct ItemCell: View {
    let item: LibraryItem
    var isSelecting = false
    var isSelected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverView(item: item)
                .overlay(alignment: .bottomTrailing) {
                    if isSelecting {
                        SelectionMark(isSelected: isSelected)
                            .padding(7)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayTitle)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                if !item.authors.isEmpty {
                    Text(item.authors)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                InkDots(collections: item.collections)
            }
        }
        .accessibilityLabel("\(item.displayTitle), \(item.kind.label)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ItemRow: View {
    let item: LibraryItem
    var isSelecting = false
    var isSelected = false

    var body: some View {
        HStack(spacing: 14) {
            CoverView(item: item).frame(width: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(item.authors.isEmpty ? item.kind.label : "\(item.kind.label), \(item.authors)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                InkDots(collections: item.collections)
            }
            Spacer(minLength: 0)
            if isSelecting {
                SelectionMark(isSelected: isSelected)
            }
        }
        .padding(.vertical, 10)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The round check mark shown on every item while selecting. Covers keep their
/// full colour either way; only the mark changes.
struct SelectionMark: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            Circle().fill(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.black.opacity(0.28)))
            Circle().strokeBorder(.white, lineWidth: 1.5)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 24, height: 24)
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .animation(.snappy(duration: 0.18), value: isSelected)
        .accessibilityHidden(true)
    }
}

/// One dot per collection, in that collection's ink.
struct InkDots: View {
    let collections: [ShelfCollection]

    var body: some View {
        if !collections.isEmpty {
            HStack(spacing: 4) {
                ForEach(collections.sorted { $0.name < $1.name }.prefix(6)) { collection in
                    Circle().fill(collection.ink.color).frame(width: 7, height: 7)
                }
            }
            .padding(.top, 1)
            .accessibilityLabel("In " + collections.map(\.name).sorted().joined(separator: ", "))
        }
    }
}

/// First launch, before there is a library.
struct WelcomeView: View {
    @Binding var showsSignIn: Bool
    @Environment(\.modelContext) private var context
    @Environment(AmazonAccount.self) private var account

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            HStack(alignment: .bottom, spacing: -22) {
                PageCover(title: "Everything you sent to your Kindle", authors: "Articles", kind: .article)
                    .frame(width: 104, height: 152)
                    .clipShape(.rect(cornerRadius: 2))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                    .rotationEffect(.degrees(-7))
                ClothCover(title: "And every book", authors: "Books")
                    .frame(width: 112, height: 164)
                    .clipShape(.rect(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
                    .zIndex(1)
                PageCover(title: "Filed where you can find them", authors: "Papers", kind: .paper)
                    .frame(width: 104, height: 152)
                    .clipShape(.rect(cornerRadius: 2))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                    .rotationEffect(.degrees(7))
            }
            VStack(spacing: 8) {
                Text("Your Kindle library, in order")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text("Sign in to Amazon to bring in your books and the documents you sent to your Kindle.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 12) {
                Button {
                    showsSignIn = true
                } label: {
                    Text("Sign in to Amazon").font(.headline).frame(maxWidth: 300).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)

                Button("Try it with a sample library") {
                    withAnimation { SampleLibrary.load(into: context) }
                }
                .font(.subheadline)
            }
            if case .failed(let message) = account.status {
                Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            } else if case .syncing(let step) = account.status {
                ProgressView(step)
            }
            Spacer()
            Spacer()
        }
        .padding(32)
    }
}
