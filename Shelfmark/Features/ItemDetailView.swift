import PhotosUI
import SwiftData
import SwiftUI

struct ItemDetailView: View {
    @Bindable var item: LibraryItem

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Query(sort: \ShelfCollection.name) private var collections: [ShelfCollection]
    @State private var photo: PhotosPickerItem?
    @State private var creating = false
    @State private var renaming = false
    @State private var deleting: [LibraryItem] = []
    @State private var draftTitle = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    CoverView(item: item)
                        .frame(maxWidth: 230)
                        .padding(.top, 8)

                    VStack(spacing: 6) {
                        Text(item.displayTitle)
                            .font(.title3.weight(.bold))
                            .multilineTextAlignment(.center)
                        if !item.authors.isEmpty {
                            Text(item.authors)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        Text("\(item.kind.label), added \(item.acquiredAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Collections").font(.headline)
                        FlowLayout(spacing: 8) {
                            ForEach(collections) { collection in
                                CollectionChip(collection: collection, isOn: item.isIn(collection)) {
                                    withAnimation(.snappy) { Library.toggle(item, in: collection) }
                                }
                            }
                            Button {
                                creating = true
                            } label: {
                                Label("New", systemImage: "plus")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .overlay(Capsule().strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 18))

                    if !item.isSample {
                        Button {
                            if let url = URL(string: "kindle://book?action=open&asin=\(item.asin)") { openURL(url) }
                        } label: {
                            Label("Open in Kindle", systemImage: "arrow.up.forward.app")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
                .padding(20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Edit", systemImage: "ellipsis") {
                        Button("Rename", systemImage: "pencil") {
                            draftTitle = item.displayTitle
                            renaming = true
                        }
                        Picker("Kind", selection: Binding(
                            get: { item.kind.id },
                            set: { item.kindRaw = $0; item.kindSource = "reader" }
                        )) {
                            ForEach(Kinds.shared.all) { Label($0.name, systemImage: $0.symbol).tag($0.id) }
                        }
                        .pickerStyle(.menu)
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("Choose cover from Photos", systemImage: "photo")
                        }
                        if item.customCover != nil {
                            Button("Remove chosen cover", systemImage: "arrow.uturn.backward") { item.customCover = nil }
                        }
                        if item.customTitle != nil {
                            Button("Restore original title", systemImage: "arrow.uturn.backward") { item.customTitle = nil }
                        }
                        if AmazonAccount.canDelete(item) {
                            Divider()
                            Button("Delete from Kindle…", systemImage: "trash", role: .destructive) { deleting = [item] }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .deleteFromKindleDialog(items: $deleting) { dismiss() }
        .onChange(of: photo) { _, picked in
            guard let picked else { return }
            Task {
                if let data = try? await picked.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    // Covers are shown small; storing a phone photo at full size would be waste.
                    let side = 900 / max(image.size.width, image.size.height)
                    let size = CGSize(width: image.size.width * min(1, side), height: image.size.height * min(1, side))
                    let scaled = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
                    item.customCover = scaled.jpegData(compressionQuality: 0.85)
                }
                photo = nil
            }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Title", text: $draftTitle)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                item.customTitle = (trimmed.isEmpty || trimmed == item.title) ? nil : trimmed
            }
        } message: {
            Text("The new title is only used in this app. Your Kindle keeps the original.")
        }
        .sheet(isPresented: $creating) {
            CollectionEditor(collection: nil) { created in
                Library.setMembership([item], in: created, member: true)
            }
        }
    }
}

/// Goes through unsorted items one at a time. Tap the collections an item
/// belongs in, then move on.
struct TriageView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \ShelfCollection.name) private var collections: [ShelfCollection]
    @State private var queue: [LibraryItem] = []
    @State private var index = 0
    @State private var filed = 0
    @State private var creating = false
    @State private var loaded = false
    private let classifier = Classifier.shared

    private var current: LibraryItem? { index < queue.count ? queue[index] : nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let item = current {
                    ProgressView(value: Double(index), total: Double(max(queue.count, 1)))
                        .padding(.horizontal, 24)
                        .padding(.top, 4)

                    ScrollView {
                        VStack(spacing: 20) {
                            VStack(spacing: 14) {
                                CoverView(item: item)
                                    .frame(maxWidth: 190)
                                Text(item.displayTitle)
                                    .font(.title3.weight(.bold))
                                    .multilineTextAlignment(.center)
                                    .lineLimit(3)
                                if !item.authors.isEmpty {
                                    Text(item.authors).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .id(item.asin)
                            .transition(.asymmetric(
                                insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .leading).combined(with: .opacity)
                            ))

                            FlowLayout(spacing: 8) {
                                ForEach(collections) { collection in
                                    CollectionChip(collection: collection, isOn: item.isIn(collection)) {
                                        withAnimation(.snappy) { Library.toggle(item, in: collection) }
                                    }
                                }
                                Button {
                                    creating = true
                                } label: {
                                    Label("New", systemImage: "plus")
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .overlay(Capsule().strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: 560)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                    }

                    let isFiled = !item.collections.isEmpty
                    // A guess from the collections' existing contents, made on the device.
                    if !isFiled, let suggested = classifier.suggestion(for: item, among: collections) {
                        Button {
                            withAnimation(.snappy) {
                                Library.setMembership([item], in: suggested, member: true)
                                filed += 1
                                index += 1
                            }
                        } label: {
                            Label("File in \(suggested.name)", systemImage: "sparkles")
                                .font(.headline)
                                .lineLimit(1)
                                .frame(maxWidth: 360)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(suggested.ink.color)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                        .accessibilityHint("Suggested from what this collection already holds")
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                    Button {
                        if isFiled { filed += 1 }
                        withAnimation(.snappy) { index += 1 }
                    } label: {
                        Text(isFiled ? "Next" : "Leave unsorted")
                            .font(.headline)
                            .frame(maxWidth: 360)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(isFiled ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .sensoryFeedback(.impact(weight: .light), trigger: index)
                } else if loaded {
                    ContentUnavailableView {
                        Label(queue.isEmpty ? "Everything has a place" : "That's all of them", systemImage: "checkmark.circle")
                    } description: {
                        Text(queue.isEmpty ? "Nothing is waiting to be sorted." : "You filed ^[\(filed) item](inflect: true).")
                    } actions: {
                        Button("Done") { dismiss() }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                }
            }
            .navigationTitle(current == nil ? "" : "\(queue.count - index) left")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                if index > 0, current != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Back", systemImage: "arrow.uturn.backward") {
                            withAnimation(.snappy) { index -= 1 }
                        }
                    }
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            // Fixed when the sorter opens, so filing an item doesn't shuffle the queue.
            let all = (try? context.fetch(FetchDescriptor<LibraryItem>(sortBy: [SortDescriptor(\.acquiredAt, order: .reverse)]))) ?? []
            queue = all.filter { $0.collections.isEmpty }
            loaded = true
        }
        .task(id: loaded) {
            guard loaded else { return }
            await classifier.suggest(for: queue, collections: collections)
        }
        .sheet(isPresented: $creating) {
            CollectionEditor(collection: nil) { created in
                if let current { Library.setMembership([current], in: created, member: true) }
            }
        }
    }
}
