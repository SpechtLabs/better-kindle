import SwiftData
import SwiftUI

/// Asks before deleting items from the Kindle library, then does it.
/// Present it by putting items into `items`.
struct DeleteFromKindleDialog: ViewModifier {
    @Binding var items: [LibraryItem]
    var onDeleted: () -> Void = {}

    @Environment(AmazonAccount.self) private var account
    @Environment(\.modelContext) private var context
    @State private var failure: String?

    private var deletable: [LibraryItem] { items.filter(AmazonAccount.canDelete) }
    private var skipped: Int { items.count - deletable.count }

    private var title: String {
        if deletable.count == 1, let only = deletable.first {
            return "Delete “\(String(only.displayTitle.prefix(60)))” from your Kindle library?"
        }
        return "Delete \(deletable.count) documents from your Kindle library?"
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                title,
                isPresented: Binding(get: { !items.isEmpty }, set: { if !$0 { items = [] } }),
                titleVisibility: .visible
            ) {
                Button(deletable.count == 1 ? "Delete document" : "Delete \(deletable.count) documents", role: .destructive) {
                    let chosen = deletable
                    items = []
                    Task {
                        failure = await account.delete(chosen, in: context)
                        if failure == nil { onDeleted() }
                    }
                }
            } message: {
                let warning = "This removes \(deletable.count == 1 ? "it" : "them") from your Amazon account and from every Kindle and app. It can’t be undone."
                if skipped > 0 {
                    Text("\(warning)\n\n^[\(skipped) book](inflect: true) will be left alone. Books you bought can’t be deleted from Shelfmark.")
                } else {
                    Text(warning)
                }
            }
            .alert(
                "Couldn’t delete",
                isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }
}

extension View {
    func deleteFromKindleDialog(items: Binding<[LibraryItem]>, onDeleted: @escaping () -> Void = {}) -> some View {
        modifier(DeleteFromKindleDialog(items: items, onDeleted: onDeleted))
    }
}
