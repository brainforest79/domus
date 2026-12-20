import SwiftUI
import SwiftData

struct SeriesListView: View {
    @Query(sort: \Series.title) private var allSeries: [Series]
    @State private var showNew = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Series").font(Theme.serif(38))
                        Text("\(allSeries.count) series").foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Button { showNew = true } label: { Label("New Series", systemImage: "plus") }
                        .buttonStyle(PillButtonStyle())
                }

                if allSeries.isEmpty {
                    ContentUnavailableView("No series yet", systemImage: "books.vertical", description: Text("Group books into a series like “A Song of Ice and Fire”."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(allSeries) { series in
                            NavigationLink(value: series) { SeriesRow(series: series) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(40)
        }
        .sheet(isPresented: $showNew) { SeriesEditor(series: nil) }
    }
}

struct SeriesRow: View {
    let series: Series

    /// Genres on any book in the series, in series order, ignoring case.
    private var genres: [String] {
        var seen = Set<String>()
        return series.sortedBooks.flatMap(\.genres).filter { seen.insert($0.lowercased()).inserted }
    }

    var body: some View {
        HStack(spacing: 18) {
            HStack(spacing: -22) {
                ForEach(Array(series.sortedBooks.prefix(3).enumerated()), id: \.element.persistentModelID) { _, book in
                    CoverView(book: book, width: 52)
                }
                if series.books.isEmpty {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.ink.opacity(0.08)).frame(width: 52, height: 78)
                }
            }
            .frame(width: 120, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                Text(series.title).font(Theme.serif(20, weight: .medium))
                Text("\(series.books.count) \(series.books.count == 1 ? "book" : "books")")
                    .font(.system(size: 12).italic())
                    .foregroundStyle(Theme.secondary)
                if !series.authorsSummary.isEmpty {
                    Text(series.authorsSummary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                if !genres.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(genres.prefix(6), id: \.self) { GenreChip(text: $0) }
                        if genres.count > 6 {
                            Text("+\(genres.count - 6)").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer()
            let readCount = series.books.filter(\.isRead).count
            Text("\(readCount) / \(series.books.count) read")
                .font(.system(size: 12))
                .foregroundStyle(Theme.accent)
        }
        .foregroundStyle(Theme.ink)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .contentShape(Rectangle())
    }
}

struct SeriesDetailView: View {
    let series: Series
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var showNewBook = false
    @State private var confirmDelete = false
    @State private var newGenre = ""
    @Query private var allBooks: [Book]

    /// The next whole volume number after the highest one already in the series.
    private var nextNumber: Double {
        let highest = series.books.flatMap(\.seriesPositions).max() ?? 0
        return highest.rounded(.down) + 1
    }

    /// Genres on any book in the series, keeping first-seen order and ignoring case.
    private var genresInSeries: [String] {
        var seen = Set<String>()
        return series.sortedBooks.flatMap(\.genres).filter { seen.insert($0.lowercased()).inserted }
    }

    private func bookCount(with genre: String) -> Int {
        series.books.filter { $0.genres.contains { $0.caseInsensitiveCompare(genre) == .orderedSame } }.count
    }

    /// Genres elsewhere in the library that the series doesn't have yet.
    private var suggestions: [String] {
        let used = Set(genresInSeries.map { $0.lowercased() })
        var seen = Set<String>()
        return allBooks.flatMap(\.genres)
            .filter { !used.contains($0.lowercased()) && seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Adds a genre to every book in the series (skipping books that already have it).
    private func addGenreToAll(_ genre: String) {
        let trimmed = genre.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        for book in series.books where !book.genres.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            book.genres.append(trimmed)
        }
        newGenre = ""
    }

    private func removeGenreFromAll(_ genre: String) {
        for book in series.books {
            book.genres.removeAll { $0.caseInsensitiveCompare(genre) == .orderedSame }
        }
    }

    private var seriesGenres: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Genres (applies to every book in the series)")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
            FlowLayout(spacing: 8) {
                ForEach(genresInSeries, id: \.self) { genre in
                    let count = bookCount(with: genre)
                    if count == series.books.count {
                        GenreChip(text: genre) { removeGenreFromAll(genre) }
                    } else {
                        // Only some books have this genre: click to give it to all of them.
                        HStack(spacing: 6) {
                            Button { addGenreToAll(genre) } label: {
                                GenreChip(text: "\(genre) · \(count)/\(series.books.count)  + all")
                            }
                            .buttonStyle(.plain)
                            .help("Only \(count) of \(series.books.count) books have this genre. Click to add it to all.")
                            Button { removeGenreFromAll(genre) } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(genre) from all books")
                        }
                    }
                }
                TextField("Add genre to all books", text: $newGenre)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .onSubmit { addGenreToAll(newGenre) }
                if !suggestions.isEmpty {
                    Menu("Existing genres") {
                        ForEach(suggestions, id: \.self) { genre in
                            Button(genre) { addGenreToAll(genre) }
                        }
                    }
                    .fixedSize()
                }
            }

            // As the user types, offer matching genres already used in the library.
            if !matchingGenres.isEmpty {
                FlowLayout(spacing: 8) {
                    Text("Matches:").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    ForEach(matchingGenres, id: \.self) { genre in
                        Button { addGenreToAll(genre) } label: { GenreChip(text: genre) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Library genres containing the typed text (case/diacritic-insensitive), excluding ones
    /// every book in the series already has.
    private var matchingGenres: [String] {
        let query = newGenre.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        var seen = Set<String>()
        return allBooks.flatMap(\.genres)
            .filter { $0.localizedStandardContains(query) && seen.insert($0.lowercased()).inserted }
            .filter { bookCount(with: $0) < series.books.count }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(series.title).font(Theme.serif(38))
                    Text("\(series.books.count) books · \(series.authorsSummary)")
                        .foregroundStyle(Theme.secondary)
                }
                seriesGenres
                BookGrid(books: series.sortedBooks, onAdd: { showNewBook = true }, addLabel: "Add book in series")
            }
            .padding(40)
        }
        .navigationTitle(series.title)
        .toolbar {
            ToolbarItemGroup {
                Button { showEditor = true } label: { Label("Edit Series", systemImage: "pencil") }
                Button { confirmDelete = true } label: { Label("Delete Series", systemImage: "trash") }
            }
        }
        .sheet(isPresented: $showEditor) { SeriesEditor(series: series) }
        .sheet(isPresented: $showNewBook) { BookEditor(series: series, nextSeriesNumber: nextNumber) }
        .confirmationDialog("Delete the series “\(series.title)”?", isPresented: $confirmDelete) {
            Button("Delete Series", role: .destructive) {
                dismiss()
                context.delete(series)
            }
        } message: {
            Text("The books stay in your library.")
        }
    }
}

/// Create or edit a series: set its title and pick which books belong to it, with their numbers.
struct SeriesEditor: View {
    let series: Series?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Book.title) private var books: [Book]

    @State private var title: String
    @State private var members: Set<PersistentIdentifier>
    @State private var numbers: [PersistentIdentifier: Double]
    @State private var filter = ""

    init(series: Series?) {
        self.series = series
        _title = State(initialValue: series?.title ?? "")
        _members = State(initialValue: Set(series?.books.map(\.persistentModelID) ?? []))
        var initial = [PersistentIdentifier: Double]()
        for book in series?.books ?? [] {
            if let number = book.seriesPosition { initial[book.persistentModelID] = number }
        }
        _numbers = State(initialValue: initial)
    }

    private var visibleBooks: [Book] {
        books.filter { filter.isEmpty || $0.title.localizedStandardContains(filter) || $0.authorsText.localizedStandardContains(filter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Series") {
                    TextField("Series title", text: $title)
                }
                Section("Books in this series (\(members.count))") {
                    TextField("Filter books", text: $filter)
                    if books.isEmpty {
                        Text("Add some books to your library first.").foregroundStyle(.secondary)
                    }
                    ForEach(visibleBooks) { book in
                        HStack {
                            Toggle(isOn: binding(for: book)) {
                                VStack(alignment: .leading) {
                                    Text(book.title)
                                    if let other = book.series, other != series {
                                        Text("Currently in “\(other.title)”").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                            if members.contains(book.persistentModelID) {
                                TextField("#", value: numberBinding(for: book), format: .number)
                                    .frame(width: 50)
                                    .multilineTextAlignment(.trailing)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(series == nil ? "Create Series" : "Save", action: save)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 520, height: 600)
    }

    private func binding(for book: Book) -> Binding<Bool> {
        let id = book.persistentModelID
        return Binding(
            get: { members.contains(id) },
            set: { isOn in
                if isOn {
                    members.insert(id)
                    if numbers[id] == nil { numbers[id] = (numbers.values.max() ?? 0).rounded(.down) + 1 }
                } else {
                    members.remove(id)
                }
            }
        )
    }

    private func numberBinding(for book: Book) -> Binding<Double?> {
        let id = book.persistentModelID
        return Binding(get: { numbers[id] }, set: { numbers[id] = $0 })
    }

    private func save() {
        let target = series ?? Series()
        if series == nil { context.insert(target) }
        target.title = title.trimmingCharacters(in: .whitespaces)

        for book in books {
            let id = book.persistentModelID
            if members.contains(id) {
                book.series = target
                book.seriesPosition = numbers[id]
            } else if book.series == target {
                book.series = nil
                book.seriesPosition = nil
            }
        }
        dismiss()
    }
}
