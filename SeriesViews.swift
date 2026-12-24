import SwiftUI
import SwiftData

extension Series {
    /// Genres on any book in the series, in series order, ignoring case.
    var allGenres: [String] {
        var seen = Set<String>()
        return sortedBooks.flatMap(\.genres).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Average star rating over the rated books, or nil when none are rated.
    var averageRating: Double? {
        let rated = books.map(\.rating).filter { $0 > 0 }
        guard !rated.isEmpty else { return nil }
        return Double(rated.reduce(0, +)) / Double(rated.count)
    }
}

/// The "add a book to this series" flow, shared by the series page and the series strip on a book page.
/// It opens the book editor with the series and next volume number filled in; "Add & Scan Next" saves
/// the book, opens the scanner, and returns to the editor (same series, next number) with the scan.
private struct SeriesBookAddingModifier: ViewModifier {
    let series: Series
    @Binding var isPresented: Bool

    private struct Step: Identifiable {
        enum Kind { case editor(BookMetadata?), scan }
        let id = UUID()
        let kind: Kind
    }

    @Query private var allBooks: [Book]
    @State private var step: Step?
    @State private var duplicateBook: Book?

    /// The next whole volume number after the highest one already in the series.
    private var nextNumber: Double {
        (series.books.flatMap(\.seriesPositions).max() ?? 0).rounded(.down) + 1
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, shown in
                guard shown else { return }
                step = Step(kind: .editor(nil))
                isPresented = false
            }
            .sheet(item: $step) { step in
                switch step.kind {
                case .editor(let metadata):
                    BookEditor(prefill: metadata, series: series, nextSeriesNumber: nextNumber) { _ in
                    } onScanNext: {
                        // Defer so this editor finishes dismissing before the scanner appears.
                        Task { @MainActor in self.step = Step(kind: .scan) }
                    }
                case .scan:
                    ScanSheet(findExisting: { isbn in
                        let key = BookLookupService.canonicalISBN(isbn)
                        return allBooks.first { BookLookupService.canonicalISBN($0.isbn) == key }
                    }, onDuplicate: { existing in
                        Task { @MainActor in duplicateBook = existing }
                    }) { metadata, _ in
                        Task { @MainActor in self.step = Step(kind: .editor(metadata)) }
                    }
                }
            }
            .alert("Already in your library",
                   isPresented: Binding(get: { duplicateBook != nil }, set: { if !$0 { duplicateBook = nil } }),
                   presenting: duplicateBook) { _ in
                Button("Scan Again") {
                    duplicateBook = nil
                    Task { @MainActor in step = Step(kind: .scan) }
                }
                Button("Done", role: .cancel) { duplicateBook = nil }
            } message: { existing in
                Text("“\(existing.title)” has this ISBN, so adding it again would create an identical copy. A different edition has a different ISBN.")
            }
    }
}

extension View {
    /// Presents the add-a-book-to-this-series flow whenever `isPresented` becomes true.
    func seriesBookAdding(series: Series, isPresented: Binding<Bool>) -> some View {
        modifier(SeriesBookAddingModifier(series: series, isPresented: isPresented))
    }
}

enum SeriesSort: String, CaseIterable, Identifiable {
    case title = "Title", genre = "Genre", rating = "Rating"
    var id: String { rawValue }
}

struct SeriesListView: View {
    @Query(sort: \Series.title) private var allSeries: [Series]
    @State private var showNew = false
    @State private var sort: SeriesSort = .title
    @State private var selectedGenres: Set<String> = []
    /// Minimum average rating; 0 means no rating filter.
    @State private var minRating = 0

    private var libraryGenres: [String] {
        var seen = Set<String>()
        return allSeries.flatMap(\.allGenres)
            .filter { seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var visibleSeries: [Series] {
        let wanted = Set(selectedGenres.map { $0.lowercased() })
        let filtered = allSeries.filter { series in
            if !wanted.isEmpty, !series.allGenres.contains(where: { wanted.contains($0.lowercased()) }) { return false }
            if minRating > 0 { return (series.averageRating ?? 0) >= Double(minRating) }
            return true
        }
        func byTitle(_ a: Series, _ b: Series) -> Bool { a.title.localizedStandardCompare(b.title) == .orderedAscending }
        switch sort {
        case .title:
            return filtered.sorted(by: byTitle)
        case .genre:
            // Series without genres go last.
            return filtered.sorted { a, b in
                let ga = a.allGenres.first ?? "", gb = b.allGenres.first ?? ""
                if ga.isEmpty != gb.isEmpty { return gb.isEmpty }
                let order = ga.localizedStandardCompare(gb)
                return order == .orderedSame ? byTitle(a, b) : order == .orderedAscending
            }
        case .rating:
            // Best rated first; unrated series go last.
            return filtered.sorted { a, b in
                let ra = a.averageRating ?? -1, rb = b.averageRating ?? -1
                return ra == rb ? byTitle(a, b) : ra > rb
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Series").font(Theme.serif(38))
                        Text("\(visibleSeries.count) of \(allSeries.count) series").foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    HStack(spacing: 16) {
                        Picker("Rating", selection: $minRating) {
                            Text("Any rating").tag(0)
                            ForEach(1...5, id: \.self) { Text("\($0)+ stars").tag($0) }
                        }
                        .frame(width: 170)
                        Picker("Sort", selection: $sort) {
                            ForEach(SeriesSort.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .frame(width: 160)
                        Button { showNew = true } label: { Label("New Series", systemImage: "plus") }
                            .buttonStyle(PillButtonStyle())
                    }
                    .fixedSize()
                }

                if !libraryGenres.isEmpty {
                    FlowLayout(spacing: 8) {
                        ForEach(libraryGenres, id: \.self) { genre in
                            let selected = selectedGenres.contains(genre)
                            Button {
                                if selected { selectedGenres.remove(genre) } else { selectedGenres.insert(genre) }
                            } label: {
                                GenreChip(text: genre, isSelected: selected)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                        if !selectedGenres.isEmpty {
                            Button("Clear") { selectedGenres.removeAll() }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 6)
                        }
                    }
                }

                if !allSeries.isEmpty && visibleSeries.isEmpty {
                    ContentUnavailableView("No matching series", systemImage: "line.3.horizontal.decrease.circle", description: Text("Try removing a genre or lowering the rating filter."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else if allSeries.isEmpty {
                    ContentUnavailableView("No series yet", systemImage: "books.vertical", description: Text("Group books into a series like “A Song of Ice and Fire”."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(visibleSeries) { series in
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
            if let average = series.averageRating {
                Label(average.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.trailing, 10)
            }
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
        .seriesBookAdding(series: series, isPresented: $showNewBook)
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
                    TextField("Series title", text: $title, prompt: Text("Series title"))
                        .labelsHidden()
                        .formField()
                }
                Section("Books in this series (\(members.count))") {
                    TextField("Filter books", text: $filter, prompt: Text("Filter books"))
                        .labelsHidden()
                        .formField()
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
                                    .labelsHidden()
                                    .formField()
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
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        target.title = title.trimmingCharacters(in: .whitespacesAndNewlines)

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
