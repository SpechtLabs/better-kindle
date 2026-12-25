import SwiftData
import SwiftUI

/// The reader's kinds: reorder, edit, add and remove.
struct KindsView: View {
    @Environment(\.modelContext) private var context
    @Query private var items: [LibraryItem]
    @State private var editing: Kind?
    @State private var removing: Kind?
    private let kinds = Kinds.shared
    private let classifier = Classifier.shared

    var body: some View {
        List {
            Section {
                ForEach(kinds.all) { kind in
                    Button {
                        editing = kind
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: kind.symbol)
                                .frame(width: 28)
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(kind.name).foregroundStyle(.primary)
                                if !kind.hint.isEmpty {
                                    Text(kind.hint).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            Spacer(minLength: 0)
                            Text("\(items.count { $0.kindRaw == kind.id })")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        if kinds.all.count > 1 {
                            Button("Delete", systemImage: "trash", role: .destructive) { removing = kind }
                        }
                    }
                }
                .onMove { kinds.move(from: $0, to: $1) }
            } footer: {
                Text("The order here is the order on the filter bar. The description tells Shelfmark what belongs in a kind when it labels new items.")
            }

            Section {
                Button("Label everything again", systemImage: "sparkles") {
                    Task { await classifier.labelKinds(in: context, again: true) }
                }
                .disabled(!classifier.isReady || classifier.isLabelling)
                if Kind.builtIn.contains(where: { !kinds.contains(id: $0.id) }) {
                    Button("Bring back the built-in kinds") { kinds.restoreBuiltIn() }
                }
            } footer: {
                if classifier.isLabelling {
                    Text("Labelling your library…")
                } else if classifier.isReady {
                    Text("Use this after adding or changing kinds. Kinds you picked by hand are kept.")
                } else {
                    Text("Labelling needs Apple Intelligence. Until it is available, documents are labelled by simple rules on their titles.")
                }
            }
        }
        .navigationTitle("Kinds")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New kind", systemImage: "plus") {
                    editing = Kind(id: UUID().uuidString, name: "", plural: "", symbol: "newspaper", style: .article, hint: "")
                }
            }
            ToolbarItem(placement: .secondaryAction) { EditButton() }
        }
        .sheet(item: $editing) { KindEditor(kind: $0) }
        .confirmationDialog(
            "Delete \(removing?.name ?? "")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete kind", role: .destructive) {
                guard let kind = removing else { return }
                kinds.remove(id: kind.id)
                // Its items get a kind again: from the model if it can, else the first kind.
                let fallback = kinds.all.first?.id ?? "book"
                for item in items where item.kindRaw == kind.id {
                    item.kindRaw = fallback
                    item.kindSource = ""
                }
                Task { await classifier.labelKinds(in: context) }
            }
        } message: {
            let count = items.count { $0.kindRaw == removing?.id }
            Text(count == 0 ? "Nothing has this kind." : "^[\(count) item](inflect: true) will be given another kind.")
        }
    }
}

struct KindEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Kind
    @State private var pluralEdited: Bool
    private let isNew: Bool

    init(kind: Kind) {
        _draft = State(initialValue: kind)
        isNew = !Kinds.shared.contains(id: kind.id)
        _pluralEdited = State(initialValue: !kind.plural.isEmpty)
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, such as Newsletter", text: $draft.name)
                        .onChange(of: draft.name) { _, name in
                            if !pluralEdited { draft.plural = name.isEmpty ? "" : name + "s" }
                        }
                    TextField("Plural, such as Newsletters", text: Binding(
                        get: { draft.plural },
                        set: { draft.plural = $0; pluralEdited = true }
                    ))
                }
                Section {
                    TextField("What belongs here", text: $draft.hint, axis: .vertical)
                        .lineLimit(2...4)
                } header: {
                    Text("Description")
                } footer: {
                    Text("For example: an issue of an email newsletter. Shelfmark reads this when it labels new items.")
                }
                Section("Symbol") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], spacing: 10) {
                        ForEach(Kind.symbols, id: \.self) { symbol in
                            let isOn = draft.symbol == symbol
                            Button {
                                draft.symbol = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.body)
                                    .frame(width: 44, height: 44)
                                    .foregroundStyle(isOn ? Color.white : Color.primary)
                                    .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(symbol)
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Picker("Cover", selection: $draft.style) {
                        Text("Book cover").tag(ItemKind.book)
                        Text("Article page").tag(ItemKind.article)
                        Text("Two-column paper").tag(ItemKind.paper)
                        Text("Document with a folded corner").tag(ItemKind.pdf)
                    }
                } footer: {
                    Text("How the cover is drawn for items of this kind that have no artwork.")
                }
            }
            .navigationTitle(isNew ? "New kind" : "Edit kind")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
                        draft.plural = draft.plural.trimmingCharacters(in: .whitespaces)
                        if draft.plural.isEmpty { draft.plural = draft.name }
                        Kinds.shared.save(draft)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}

/// Tests the collection suggestions against the reader's own library: every
/// filed item is hidden from its collections in turn, and the model is asked
/// where it belongs.
struct SuggestionCheckView: View {
    @Query(sort: \LibraryItem.acquiredAt, order: .reverse) private var items: [LibraryItem]
    @Query(sort: \ShelfCollection.name) private var collections: [ShelfCollection]
    @State private var checks: [Classifier.Check] = []
    @State private var isRunning = false
    @State private var finished = false
    private let classifier = Classifier.shared

    private func count(_ outcome: Classifier.Check.Outcome) -> Int {
        checks.count { $0.outcome == outcome }
    }

    var body: some View {
        List {
            Section {
                if !classifier.isReady {
                    Text("This check needs Apple Intelligence, which is not available on this device right now.")
                        .foregroundStyle(.secondary)
                } else if isRunning {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Checked \(checks.count) so far…")
                    }
                } else {
                    Button(finished ? "Run again" : "Run the check") { run() }
                }
                if !checks.isEmpty {
                    LabeledContent("Right collection", value: "\(count(.right))")
                    LabeledContent("Wrong collection", value: "\(count(.wrong))")
                    LabeledContent("No suggestion", value: "\(count(.silent))")
                    if count(.failed) > 0 {
                        LabeledContent("Model gave no answer", value: "\(count(.failed))")
                    }
                }
            } footer: {
                if count(.failed) > 0, let reason = Classifier.lastFailure {
                    Text("Last error: \(reason)")
                } else {
                    Text("Each item already in a collection is taken out for a moment and Shelfmark guesses where it belongs. Nothing in your library is changed.")
                }
            }

            if !checks.isEmpty {
                Section("Items") {
                    ForEach(checks) { check in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(check.title).font(.subheadline.weight(.medium)).lineLimit(2)
                            switch check.outcome {
                            case .right:
                                Label(check.suggested ?? "", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            case .wrong:
                                Label("\(check.suggested ?? ""), but it is in \(check.actual)", systemImage: "xmark.circle.fill")
                                    .foregroundStyle(.red)
                            case .silent:
                                Label("No suggestion. It is in \(check.actual)", systemImage: "minus.circle")
                                    .foregroundStyle(.secondary)
                            case .failed:
                                Label("The model gave no answer", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.footnote)
                    }
                }
            }
        }
        .navigationTitle("Check suggestions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run() {
        checks = []
        isRunning = true
        finished = false
        Task {
            await classifier.check(items: items, collections: collections) { checks.append($0) }
            isRunning = false
            finished = true
        }
    }
}
