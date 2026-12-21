import SwiftUI
import SwiftData

/// Row of shelf tabs shown above the library: "All Books", each shelf, and a "New Shelf" button.
struct ShelfBar: View {
    let shelves: [Shelf]
    @Binding var selected: Shelf?
    let onNew: () -> Void
    let onEdit: (Shelf) -> Void
    let onDelete: (Shelf) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            tab("All Books", symbol: "books.vertical", isSelected: selected == nil) { selected = nil }
            ForEach(shelves) { shelf in
                tab(shelf.name, symbol: "tray.full", isSelected: selected?.persistentModelID == shelf.persistentModelID) {
                    selected = shelf
                }
                .contextMenu {
                    Button("Edit Shelf…", systemImage: "pencil") { onEdit(shelf) }
                    Button("Delete Shelf", systemImage: "trash", role: .destructive) { onDelete(shelf) }
                }
            }
            Button(action: onNew) {
                Label("New Shelf", systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
            .buttonStyle(.plain)
        }
    }

    private func tab(_ title: String, symbol: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : Theme.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(isSelected ? Theme.accent : Theme.panel))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Create or edit a shelf: a name, any number of genres, and specific titles.
struct ShelfEditor: View {
    let shelf: Shelf?
    /// Called with the saved shelf.
    var onSave: ((Shelf) -> Void)?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Book.title) private var books: [Book]

    @State private var name: String
    @State private var genres: [String]
    @State private var chosen: Set<PersistentIdentifier>
    @State private var titleSearch = ""

    init(shelf: Shelf?, onSave: ((Shelf) -> Void)? = nil) {
        self.shelf = shelf
        self.onSave = onSave
        _name = State(initialValue: shelf?.name ?? "")
        _genres = State(initialValue: shelf?.genres ?? [])
        _chosen = State(initialValue: Set(shelf?.books.map(\.persistentModelID) ?? []))
    }

    private var allGenres: [String] {
        var seen = Set<String>()
        return books.flatMap(\.genres)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Above this many books the full checklist gets unwieldy, so a search field is shown instead.
    private let searchThreshold = 10

    private var usesSearch: Bool { books.count > searchThreshold }

    private var query: String { titleSearch.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Books matching the search, by title or author; every word must match one of the two.
    private var searchResults: [Book] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        return books.filter { book in
            words.allSatisfy { book.title.localizedStandardContains($0) || book.authorsText.localizedStandardContains($0) }
        }
    }

    private var chosenBooks: [Book] {
        books.filter { chosen.contains($0.persistentModelID) }
    }

    private func toggle(_ book: Book) {
        if chosen.contains(book.persistentModelID) { chosen.remove(book.persistentModelID) } else { chosen.insert(book.persistentModelID) }
    }

    private func bookLabel(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(book.title.isEmpty ? "Untitled" : book.title)
            if !book.authorsText.isEmpty {
                Text(book.authorsText).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Titles picker: a plain checklist for small libraries, a search field with results for large ones.
    @ViewBuilder
    private var titlesPicker: some View {
        if usesSearch {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search by title or author", text: $titleSearch, prompt: Text("Search by title or author"))
                    .labelsHidden()
                if !titleSearch.isEmpty {
                    Button { titleSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search")
                }
            }
            .formField()
            if !query.isEmpty {
                let results = searchResults
                if results.isEmpty {
                    Text("No matching books.").foregroundStyle(.secondary)
                }
                ForEach(results.prefix(20)) { book in
                    Button { toggle(book) } label: {
                        HStack {
                            bookLabel(book)
                            Spacer()
                            Image(systemName: chosen.contains(book.persistentModelID) ? "checkmark.circle.fill" : "plus.circle")
                                .foregroundStyle(chosen.contains(book.persistentModelID) ? Theme.accent : Color.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if results.count > 20 {
                    Text("Showing 20 of \(results.count) — keep typing to narrow it down.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !chosenBooks.isEmpty {
                Text("On this shelf").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(chosenBooks) { book in
                    HStack {
                        bookLabel(book)
                        Spacer()
                        Button { toggle(book) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Remove \(book.title)")
                    }
                }
            }
        } else {
            ForEach(books) { book in
                Toggle(isOn: Binding(get: { chosen.contains(book.persistentModelID) }, set: { _ in toggle(book) })) {
                    bookLabel(book)
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Name") {
                    TextField("Shelf name", text: $name, prompt: Text("Shelf name"))
                        .labelsHidden()
                        .formField()
                }
                Section("Genres") {
                    VStack(alignment: .leading, spacing: 8) {
                        if !genres.isEmpty {
                            FlowLayout {
                                ForEach(genres, id: \.self) { genre in
                                    GenreChip(text: genre) { genres.removeAll { $0 == genre } }
                                }
                            }
                        }
                        let remaining = allGenres.filter { genre in !genres.contains { $0.lowercased() == genre.lowercased() } }
                        Menu("Add genre") {
                            ForEach(remaining, id: \.self) { genre in
                                Button(genre) { genres.append(genre) }
                            }
                        }
                        .disabled(remaining.isEmpty)
                        .fixedSize()
                        Text("Every book with any of these genres is on the shelf.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Titles (\(chosen.count) chosen)") {
                    titlesPicker
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(shelf == nil ? "Create Shelf" : "Save", action: save)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .frame(width: 520, height: 680)
    }

    private func save() {
        let target = shelf ?? Shelf()
        if shelf == nil { context.insert(target) }
        target.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        target.genres = genres
        target.books = books.filter { chosen.contains($0.persistentModelID) }
        onSave?(target)
        dismiss()
    }
}
