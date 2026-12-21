import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// A cover with title and author underneath, plus read/loan badges.
struct BookCard: View {
    let book: Book
    var width: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CoverView(book: book, width: width)
                .overlay(alignment: .topTrailing) { badges }
                .selectionMark(book)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                if let label = book.seriesLabel ?? book.authorList.first {
                    Text(label)
                        .font(.system(size: 12).italic())
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
            .foregroundStyle(Theme.ink)
        }
        .contentShape(Rectangle())
    }

    private var badges: some View {
        VStack(spacing: 4) {
            if book.isWishlist { badge("heart.fill", Color.purple) }
            if book.isReading { badge("book.fill", .orange) }
            if book.isDNF { badge("xmark", .gray) }
            if book.isRead { badge("checkmark", .green) }
            if book.isOnLoan { badge("arrow.left.arrow.right", Theme.accent) }
        }
        .padding(6)
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(color))
            .shadow(radius: 2)
    }
}

/// Adaptive grid of book cards that push the detail view.
struct BookGrid: View {
    let books: [Book]
    /// When set, a dashed "add" tile is shown after the books and calls this when clicked.
    var onAdd: (() -> Void)?
    var addLabel = "Add book"
    /// Cover width; smaller values give a denser grid.
    var coverWidth: CGFloat = 150
    @State private var finishedBook: Book?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: coverWidth, maximum: coverWidth + 40), spacing: coverWidth < 120 ? 20 : 28, alignment: .top)], alignment: .leading, spacing: coverWidth < 120 ? 24 : 34) {
            ForEach(books) { book in
                BookLink(book: book, marksSelection: false) {
                    BookCard(book: book, width: coverWidth)
                }
                .modifier(BookContextMenu(book: book, finishedBook: $finishedBook))
            }
            if let onAdd {
                Button(action: onAdd) { AddBookTile(label: addLabel, width: coverWidth) }
                    .buttonStyle(.plain)
            }
        }
        .sheet(item: $finishedBook) { FinishedBookSheet(book: $0) }
    }
}

/// "Finished in [month] [year]" pickers that edit a book's finish date, so books read in the past
/// can be backdated. Only the month and year are chosen; the date is stored as the 1st of that month.
struct FinishedDatePicker: View {
    @Bindable var book: Book
    private let calendar = Calendar.current

    private var now: Date { .now }
    private var currentYear: Int { calendar.component(.year, from: now) }
    private var currentMonth: Int { calendar.component(.month, from: now) }

    private var year: Int { calendar.component(.year, from: book.dateRead ?? now) }
    private var month: Int { calendar.component(.month, from: book.dateRead ?? now) }

    /// Months that can be picked for a year (none in the future).
    private func months(in year: Int) -> [Int] {
        Array(1...(year == currentYear ? currentMonth : 12))
    }

    private func set(year: Int, month: Int) {
        // Moving to the current year can leave the month in the future; clamp it.
        let month = min(month, year == currentYear ? currentMonth : 12)
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = 1
        book.dateRead = calendar.date(from: parts)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("Finished in").font(.system(size: 13)).foregroundStyle(Theme.secondary)
            Picker("Month", selection: Binding(get: { month }, set: { set(year: year, month: $0) })) {
                ForEach(months(in: year), id: \.self) { Text(calendar.monthSymbols[$0 - 1]).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Picker("Year", selection: Binding(get: { year }, set: { set(year: $0, month: month) })) {
                ForEach((1950...currentYear).reversed(), id: \.self) { Text(String($0)).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// Shown right after a book is marked as read: cover, title, star rating and a review.
/// Edits save straight to the book, so closing with "Done" or "Skip" keeps whatever was entered.
struct FinishedBookSheet: View {
    @Bindable var book: Book
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Text("You finished a book!").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
            CoverView(book: book, width: 120)
            VStack(spacing: 4) {
                Text(book.title.isEmpty ? "Untitled" : book.title)
                    .font(Theme.serif(22))
                    .multilineTextAlignment(.center)
                if !book.authorsText.isEmpty {
                    Text(book.authorsText).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }

            FinishedDatePicker(book: book)

            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        book.rating = book.rating == star ? 0 : star
                    } label: {
                        Image(systemName: star <= book.rating ? "star.fill" : "star")
                            .font(.system(size: 28))
                            .foregroundStyle(star <= book.rating ? Color.orange : Theme.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(star) star\(star == 1 ? "" : "s")")
                    .focusEffectDisabled()
                }
            }

            TextEditor(text: $book.review)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(height: 120)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.7)))
                .overlay(alignment: .topLeading) {
                    if book.review.isEmpty {
                        Text("Write a review (optional)…")
                            .foregroundStyle(Theme.secondary)
                            .padding(15)
                            .allowsHitTesting(false)
                    }
                }

            HStack {
                Spacer()
                Button(book.rating == 0 && book.review.isEmpty ? "Skip" : "Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Done") { dismiss() }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 420)
        .background(Theme.panel)
    }
}

/// Dashed book outline with a plus sign, sized like a BookCard cover.
struct AddBookTile: View {
    let label: String
    var width: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(Theme.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .frame(width: width, height: width * 1.5)
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: width / 4, weight: .light))
                        .foregroundStyle(Theme.secondary)
                }
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(width: width, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

enum ReadFilter: String, CaseIterable, Identifiable {
    case all = "All", reading = "Reading", unread = "Unread", read = "Read", dnf = "DNF", wishlist = "Wishlist"
    var id: String { rawValue }
}

enum BookSort: String, CaseIterable, Identifiable {
    case title = "Title", author = "Author", genre = "Genre", recent = "Recently Added"
    var id: String { rawValue }
}

struct LibraryView: View {
    @Query(sort: \Book.title) private var books: [Book]
    @State private var filter: ReadFilter = .all
    @State private var sort: BookSort = .title
    @State private var selectedGenres: Set<String> = []
    @Query(sort: \Shelf.name) private var shelves: [Shelf]
    @Environment(\.modelContext) private var context
    @State private var selectedShelf: Shelf?
    @State private var showNewShelf = false
    @State private var editingShelf: Shelf?
    @State private var shelfToDelete: Shelf?
    @Environment(BookSelection.self) private var selection
    @State private var showGenres = false
    /// Remembered between launches; covers is the default.
    @AppStorage("libraryLayout") private var layoutRaw = LibraryLayout.covers.rawValue

    private var layout: LibraryLayout { LibraryLayout(rawValue: layoutRaw) ?? .covers }

    /// Every genre in the library, sorted alphabetically (case-insensitive, deduplicated).
    private var allGenres: [String] {
        var seen = Set<String>()
        return books.flatMap(\.genres)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var visibleBooks: [Book] {
        let wanted = Set(selectedGenres.map { $0.lowercased() })
        let filtered = books.filter {
            if let selectedShelf, !selectedShelf.includes($0) { return false }
            // With genres selected, a book must have at least one of them.
            if !wanted.isEmpty, !$0.genres.contains(where: { wanted.contains($0.lowercased()) }) { return false }
            return switch filter {
            case .all: true
            case .reading: $0.isReading
            case .read: $0.isRead
            case .dnf: $0.isDNF
            case .unread: !$0.isRead && !$0.isReading && !$0.isDNF && !$0.isWishlist
            case .wishlist: $0.isWishlist
            }
        }
        return sortedGrouped(filtered)
    }

    /// Turns Select mode on or off; styled like the Genres chip beside it.
    private var selectButton: some View {
        let active = selection.isSelecting
        return Button {
            if active { selection.stop() } else { selection.isSelecting = true }
        } label: {
            Label(active ? "Done" : "Select", systemImage: active ? "checkmark" : "checkmark.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.white : Theme.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(active ? Theme.ink : Theme.panel))
        }
        .buttonStyle(.plain)
        .disabled(books.isEmpty)
    }

    /// Chip at the far right of the shelf row; opens the genre filter in a popover.
    private var genreFilterButton: some View {
        let active = !selectedGenres.isEmpty
        return Button { showGenres = true } label: {
            Label(active ? "Genres · \(selectedGenres.count)" : "Genres", systemImage: "tag")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.white : Theme.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(active ? Theme.ink : Theme.panel))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showGenres, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Filter by genre").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if active {
                        Button("Clear") { selectedGenres.removeAll() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }
                }
                ScrollView {
                    FlowLayout(spacing: 8) {
                        ForEach(allGenres, id: \.self) { genre in
                            let selected = selectedGenres.contains(genre)
                            Button {
                                if selected { selectedGenres.remove(genre) } else { selectedGenres.insert(genre) }
                            } label: {
                                GenreChip(text: genre, isSelected: selected)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 360)
            }
            .padding(16)
            .frame(width: 420)
        }
        .help("Filter by genre")
    }

    /// Sorts by the chosen field. Books in the same series stay together, ordered by their position
    /// (first book first), and the series as a whole sorts by its first book's field.
    private func sortedGrouped(_ books: [Book]) -> [Book] {
        func position(_ book: Book) -> Double { book.seriesPosition ?? .greatestFiniteMagnitude }
        func text(_ book: Book) -> String {
            switch sort {
            case .title: book.series?.title ?? book.title
            case .author: book.authorsText
            case .genre: book.genres.first ?? ""
            case .recent: ""
            }
        }

        // Within a series, the lowest-numbered book represents the whole series.
        var leader: [PersistentIdentifier: Book] = [:]
        for book in books {
            guard let id = book.series?.persistentModelID else { continue }
            if let current = leader[id], position(current) <= position(book) { continue }
            leader[id] = book
        }
        func rep(_ book: Book) -> Book {
            book.series.flatMap { leader[$0.persistentModelID] } ?? book
        }

        return books.sorted { a, b in
            let ra = rep(a), rb = rep(b)
            if sort == .recent {
                if ra.dateAdded != rb.dateAdded { return ra.dateAdded > rb.dateAdded }
            } else {
                // Books without a genre sort last.
                if sort == .genre, ra.genres.isEmpty != rb.genres.isEmpty { return rb.genres.isEmpty }
                let order = text(ra).localizedStandardCompare(text(rb))
                if order != .orderedSame { return order == .orderedAscending }
            }
            // Same group: keep a series together, then order by position, then title.
            if let sa = a.series, let sb = b.series, sa.persistentModelID == sb.persistentModelID {
                if position(a) != position(b) { return position(a) < position(b) }
            } else if a.series != nil || b.series != nil {
                let ka = a.series?.title ?? a.title, kb = b.series?.title ?? b.title
                let order = ka.localizedStandardCompare(kb)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Your Library").font(Theme.serif(38))
                        Text("\(visibleBooks.count) of \(books.count) books")
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    HStack(spacing: 20) {
                        Picker("Filter", selection: $filter) {
                            ForEach(ReadFilter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 400)
                        Picker("Sort", selection: $sort) {
                            ForEach(BookSort.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .frame(width: 190)
                        Picker("Layout", selection: $layoutRaw) {
                            ForEach(LibraryLayout.allCases) { option in
                                Label(option.rawValue, systemImage: option.symbol)
                                    .labelStyle(.iconOnly)
                                    .help(option.rawValue)
                                    .tag(option.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 140)
                    }
                    .fixedSize()
                }

                HStack(alignment: .top, spacing: 16) {
                    ShelfBar(shelves: shelves, selected: $selectedShelf,
                             onNew: { showNewShelf = true },
                             onEdit: { editingShelf = $0 },
                             onDelete: { shelfToDelete = $0 })
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        if !allGenres.isEmpty { genreFilterButton }
                        selectButton
                    }
                }

                if let selectedShelf {
                    HStack(spacing: 12) {
                        Text(selectedShelf.summary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        Button("Edit Shelf") { editingShelf = selectedShelf }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.accent)
                        Button("Delete Shelf") { shelfToDelete = selectedShelf }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.red)
                    }
                }

                if books.isEmpty {
                    EmptyLibraryView()
                } else {
                    BookLayoutView(books: visibleBooks, layout: layout)
                }
            }
            .padding(40)
        }
        .selectionSupport(visibleBooks)
        .sheet(isPresented: $showNewShelf) {
            ShelfEditor(shelf: nil) { selectedShelf = $0 }
        }
        .sheet(item: $editingShelf) { ShelfEditor(shelf: $0) }
        .confirmationDialog("Delete the shelf “\(shelfToDelete?.name ?? "")”?",
                            isPresented: Binding(get: { shelfToDelete != nil }, set: { if !$0 { shelfToDelete = nil } })) {
            Button("Delete Shelf", role: .destructive) {
                if let shelf = shelfToDelete {
                    if selectedShelf?.persistentModelID == shelf.persistentModelID { selectedShelf = nil }
                    context.delete(shelf)
                }
                shelfToDelete = nil
            }
        } message: {
            Text("The books stay in your library.")
        }
    }
}

struct EmptyLibraryView: View {
    var body: some View {
        ContentUnavailableView("No books yet", systemImage: "books.vertical", description: Text("Use the + button to scan an ISBN or add a book by hand."))
            .frame(maxWidth: .infinity, minHeight: 300)
    }
}

// MARK: - Detail

/// Entry point for a book page. Jumping to another book in the same series swaps the content in
/// place, so Back still returns to wherever you came from instead of retracing every book you visited.
struct BookDetailView: View {
    let book: Book
    @State private var selected: Book?

    var body: some View {
        let shown = selected ?? book
        BookDetailContent(book: shown) { selected = $0 }
            .id(shown.persistentModelID)
    }
}

private struct BookDetailContent: View {
    @Bindable var book: Book
    let onSelectBook: (Book) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var showLoan = false
    @State private var showFinished = false
    @State private var confirmDelete = false
    @State private var showEPUBImporter = false
    @State private var epubError: String?

    var body: some View {
        ScrollView {
            ZStack(alignment: .top) {
                // Two-tone backdrop: darker hero band on top, lighter panel the cover overlaps.
                VStack(spacing: 0) {
                    Theme.background.frame(height: bandHeight)
                    Theme.panel
                        .shadow(color: .black.opacity(0.06), radius: 14, y: -4)
                }

                content
            }
        }
        .background(Theme.panel)
        .task(id: book.authorsText) {
            // Covers existing books too: authors that were never looked up get fetched on first view.
            await AuthorStore.ensureAuthors(for: book, in: context)
        }
        .navigationTitle(book.title)
        .toolbar {
            ToolbarItemGroup {
                Button { showEditor = true } label: { Label("Edit", systemImage: "pencil") }
                Button { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
            }
        }
        .sheet(isPresented: $showEditor) { BookEditor(book: book) }
        .sheet(isPresented: $showLoan) { LoanSheet(book: book) }
        .sheet(isPresented: $showFinished) { FinishedBookSheet(book: book) }
        .fileImporter(isPresented: $showEPUBImporter, allowedContentTypes: [.epub]) { result in
            guard case .success(let url) = result else { return }
            Task {
                do {
                    let epub = try await Task.detached(priority: .userInitiated) { try EPUBImport.read(from: url) }.value
                    book.attach(epub)
                } catch {
                    epubError = error.localizedDescription
                }
            }
        }
        .alert("Couldn't add EPUB", isPresented: Binding(get: { epubError != nil }, set: { if !$0 { epubError = nil } })) {
            Button("OK") { epubError = nil }
        } message: {
            Text(epubError ?? "")
        }
        .confirmationDialog("Delete “\(book.title)”?", isPresented: $confirmDelete) {
            Button("Delete Book", role: .destructive) {
                dismiss()
                context.delete(book)
            }
        } message: {
            Text("This can't be undone.")
        }
    }

    /// Height of the darker top band; the cover straddles its bottom edge.
    private let heroHeight: CGFloat = 270
    /// Measured height of the hero text (title, author, genres...), which varies with the title length.
    @State private var heroTextHeight: CGFloat = 0
    /// The band grows with the text so a long title never pushes the genre chips across its edge.
    /// (50 is the content's top padding, 32 the breathing room between the chips and the band's edge.)
    private var bandHeight: CGFloat { max(heroHeight, 50 + heroTextHeight + 32) }

    private var content: some View {
        VStack(alignment: .leading, spacing: 44) {
            HStack(alignment: .top, spacing: 64) {
                if book.hasEPUB {
                    // EPUBs show the book itself: closed with its cover, or open on two pages while being read.
                    EPUBBookDisplay(book: book)
                } else {
                    EditableCover(book: book, width: 230) { showEditor = true }
                        .shadow(color: .black.opacity(0.2), radius: 24, x: -6, y: 14)
                }

                VStack(alignment: .leading, spacing: 0) {
                    // Hero text sits in the top band.
                    VStack(alignment: .leading, spacing: 14) {
                        Text(book.title.isEmpty ? "Untitled" : book.title)
                            .font(Theme.serif(42))
                            .fixedSize(horizontal: false, vertical: true)
                        if !book.authorsText.isEmpty {
                            Text(book.authorsText).font(.system(size: 16, weight: .semibold))
                        }
                        if let series = book.series {
                            NavigationLink(value: series) {
                                Label(book.seriesLabel ?? series.title, systemImage: "books.vertical")
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                        if !book.summary.isEmpty {
                            Text(book.summary)
                                .font(.system(size: 13).italic())
                                .foregroundStyle(Theme.ink.opacity(0.8))
                                .lineLimit(2)
                        }
                        if !book.genres.isEmpty {
                            FlowLayout(spacing: 8) {
                                ForEach(book.genres, id: \.self) { GenreChip(text: $0) }
                            }
                            .padding(.top, 4)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heroTextHeight = $0 }
                    .padding(.bottom, 32)
                    .frame(minHeight: heroHeight - 50, alignment: .topLeading)

                    // Actions sit on the lighter panel, followed by a hairline divider.
                    VStack(alignment: .leading, spacing: 18) {
                        actions
                        if book.isOnLoan { loanBanner }
                        Divider()
                    }
                    .padding(.top, 36)
                }
                .frame(maxWidth: 520, alignment: .leading)
            }

            if let series = book.series, series.books.count > 1 {
                SeriesBookStrip(series: series, current: book, onSelect: onSelectBook)
            }

            Group {
                HStack(alignment: .top, spacing: 60) {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle("Description")
                        Text(book.summary.isEmpty ? "No description yet." : book.summary)
                            .font(.system(size: 13))
                            .foregroundStyle(book.summary.isEmpty ? Theme.secondary : Theme.ink)
                            .lineSpacing(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 16) {
                        detail("Publisher", book.publisher)
                        detail("Published", book.publishedYear.map { String($0) } ?? "")
                        detail("Language", book.language)
                        detail("Pages", book.pageCount.map { String($0) } ?? "")
                        detail("ISBN", book.isbn)
                        detail("Added", book.dateAdded.formatted(date: .abbreviated, time: .omitted))
                        if book.isReading, let started = book.dateStarted { detail("Started", started.formatted(date: .abbreviated, time: .omitted)) }
                if book.isDNF, let dnf = book.dateDNF { detail("Stopped", dnf.formatted(date: .abbreviated, time: .omitted)) }
                if let dateRead = book.dateRead { detail("Finished", dateRead.formatted(.dateTime.month(.wide).year())) }
                    }
                    .frame(width: 240, alignment: .leading)
                }

                AuthorCards(book: book)

                if book.isRead { ratingAndReview }

                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("Notes")
                    TextEditor(text: $book.notes)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .frame(minHeight: 140)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.7)))
                        .overlay(alignment: .topLeading) {
                            if book.notes.isEmpty {
                                Text("Write your thoughts, favourite quotes, where you left off…")
                                    .foregroundStyle(Theme.secondary)
                                    .padding(15)
                                    .allowsHitTesting(false)
                            }
                        }
                }
            }
        }
        .padding(.horizontal, 64)
        .padding(.top, 50)
        .padding(.bottom, 48)
        .frame(maxWidth: 1000, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        FlowLayout(spacing: 10) {
            if book.isWishlist {
                Button {
                    book.markOwned()
                } label: {
                    Label("I Own This Now", systemImage: "checkmark.seal")
                }
                .buttonStyle(PillButtonStyle())
            }
            if !book.isWishlist {
            if book.hasEPUB {
                NavigationLink(value: ReadRoute(book: book)) {
                    Label(book.isRead ? "Read Again" : book.epubProgress > 0.005 ? "Continue Reading" : "Start Reading",
                          systemImage: "book.pages")
                }
                .buttonStyle(PillButtonStyle())
                .contextMenu {
                    Button("Remove EPUB File", role: .destructive) { book.removeEPUB() }
                }
            } else {
                Button { showEPUBImporter = true } label: {
                    Label("Attach EPUB…", systemImage: "doc.badge.plus")
                }
                .buttonStyle(PillButtonStyle(filled: false))
            }

            // EPUBs already have the button above (opening the reader starts reading); the book itself closes it.
            if !book.isRead && !book.hasEPUB {
                Button {
                    book.setReading(!book.isReading)
                } label: {
                    Label(book.isReading ? "Reading Now" : "Start Reading",
                          systemImage: book.isReading ? "book.fill" : "book")
                }
                .buttonStyle(PillButtonStyle(filled: !book.isReading))
            }

            Button {
                book.setRead(!book.isRead)
                if book.isRead { showFinished = true }
            } label: {
                Label(book.isRead ? "Read" : "Mark as Read", systemImage: book.isRead ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .buttonStyle(PillButtonStyle(filled: false))

            Button {
                book.setDNF(!book.isDNF)
            } label: {
                Label(book.isDNF ? "DNF" : "Did Not Finish", systemImage: book.isDNF ? "xmark.circle.fill" : "xmark.circle")
            }
            .buttonStyle(PillButtonStyle(filled: false))

            Button { showLoan = true } label: {
                Label(book.isOnLoan ? "Loan Details" : "Loan…", systemImage: "arrow.left.arrow.right")
            }
            .buttonStyle(PillButtonStyle(filled: false))
            }

            ShareLink(item: shareText) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(CircleIconStyle())
        }
        .padding(.top, 6)
    }

    /// Star rating and written review, shown once the book is marked as read.
    private var ratingAndReview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                sectionTitle("Your Rating")
                HStack(spacing: 4) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            // Clicking the current rating again clears it.
                            book.rating = book.rating == star ? 0 : star
                        } label: {
                            Image(systemName: star <= book.rating ? "star.fill" : "star")
                                .font(.system(size: 20))
                                .foregroundStyle(star <= book.rating ? Color.orange : Theme.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(star) star\(star == 1 ? "" : "s")")
                        .focusEffectDisabled()
                    }
                }
                if book.rating > 0 {
                    Text("\(book.rating) / 5").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            FinishedDatePicker(book: book)
            TextEditor(text: $book.review)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(minHeight: 110)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.7)))
                .overlay(alignment: .topLeading) {
                    if book.review.isEmpty {
                        Text("Write a review of this book…")
                            .foregroundStyle(Theme.secondary)
                            .padding(15)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var loanBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.left.arrow.right").foregroundStyle(Theme.accent)
            Text(loanDescription).font(.system(size: 13))
            Button("Mark Returned") { book.returnLoan() }
                .buttonStyle(.link)
        }
        .padding(.top, 4)
    }

    private var loanDescription: String {
        let who = book.loanFriend.isEmpty ? "a friend" : book.loanFriend
        let since = book.loanDate.map { " since \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return book.loanStatus == .lentOut ? "Lent to \(who)\(since)" : "Borrowed from \(who)\(since)"
    }

    private var shareText: String {
        var text = book.title
        if !book.authorsText.isEmpty { text += " by \(book.authorsText)" }
        if !book.isbn.isEmpty { text += " (ISBN \(book.isbn))" }
        return text
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .semibold))
    }

    @ViewBuilder
    private func detail(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                sectionTitle(label)
                Text(value).font(.system(size: 13)).foregroundStyle(Theme.ink.opacity(0.85))
            }
        }
    }
}

struct LoanSheet: View {
    @Bindable var book: Book
    @Environment(\.dismiss) private var dismiss
    @State private var status: LoanStatus
    @State private var friend: String
    @State private var date: Date

    init(book: Book) {
        self.book = book
        _status = State(initialValue: book.loanStatus)
        _friend = State(initialValue: book.loanFriend)
        _date = State(initialValue: book.loanDate ?? .now)
    }

    var body: some View {
        Form {
            Picker("Status", selection: $status) {
                ForEach(LoanStatus.allCases) { Text($0.label).tag($0) }
            }
            if status != .none {
                TextField(status.friendPrompt, text: $friend, prompt: Text(status.friendPrompt))
                    .labelsHidden()
                    .formField()
                DatePicker("Date", selection: $date, displayedComponents: .date)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    if status == .none {
                        book.returnLoan()
                    } else {
                        book.loanStatus = status
                        book.loanFriend = friend.trimmingCharacters(in: .whitespacesAndNewlines)
                        book.loanDate = date
                    }
                    dismiss()
                }
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// "About the author" cards for the book's authors, shown once online details have been found.
private struct AuthorCards: View {
    let book: Book
    @Query private var allAuthors: [Author]

    private var authors: [Author] {
        book.authorList.prefix(3).compactMap { name in
            allAuthors.first { $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.hasDetails }
        }
    }

    var body: some View {
        ForEach(authors) { AuthorCard(author: $0, bookTitle: book.title) }
    }
}

private struct AuthorCard: View {
    let author: Author
    let bookTitle: String
    @State private var isRefreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("About the author").font(.system(size: 14, weight: .semibold))
            HStack(alignment: .top, spacing: 20) {
                photo
                VStack(alignment: .leading, spacing: 6) {
                    Text(author.name).font(Theme.serif(20))
                    if !author.tagline.isEmpty {
                        Text(author.tagline).font(.system(size: 12).italic()).foregroundStyle(Theme.secondary)
                    }
                    if !author.bio.isEmpty {
                        Text(author.bio)
                            .font(.system(size: 13))
                            .lineSpacing(4)
                            .foregroundStyle(Theme.ink.opacity(0.85))
                            .lineLimit(6)
                            .padding(.top, 2)
                    }
                    if let url = URL(string: author.sourceURLString), !author.sourceName.isEmpty {
                        Link("Source: \(author.sourceName)", destination: url)
                            .font(.system(size: 11))
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.background.opacity(0.6)))
        .overlay(alignment: .topTrailing) {
            if isRefreshing { ProgressView().controlSize(.small).padding(14) }
        }
        .contextMenu {
            // Lets the user retry if the automatic match was wrong or out of date.
            Button("Refresh Author Info") {
                isRefreshing = true
                Task {
                    await AuthorStore.refresh(author, bookTitle: bookTitle)
                    isRefreshing = false
                }
            }
        }
    }

    @ViewBuilder
    private var photo: some View {
        if let data = author.photoData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 96, height: 96)
                .clipShape(Circle())
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: 36))
                .foregroundStyle(Theme.secondary)
                .frame(width: 96, height: 96)
                .background(Circle().fill(Theme.ink.opacity(0.06)))
        }
    }
}

/// A cover that shows a pen badge on hover; clicking it opens the editor.
private struct EditableCover: View {
    let book: Book
    var width: CGFloat
    let onEdit: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onEdit) {
            CoverView(book: book, width: width)
                .overlay {
                    ZStack {
                        Color.black.opacity(0.35)
                        Image(systemName: "pencil")
                            .font(.system(size: width / 6, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(width / 14)
                            .background(Circle().fill(Theme.ink.opacity(0.75)))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .opacity(isHovering ? 1 : 0)
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeInOut(duration: 0.15), value: isHovering)
        .accessibilityLabel("Edit book")
    }
}

/// Every book in the series as a row of covers with their numbers; click one to jump to it.
private struct SeriesBookStrip: View {
    let series: Series
    let current: Book
    let onSelect: (Book) -> Void
    @State private var showNewBook = false

    /// The next whole volume number after the highest one already in the series.
    private var nextNumber: Double {
        (series.books.flatMap(\.seriesPositions).max() ?? 0).rounded(.down) + 1
    }

    private var books: [Book] { series.sortedBooks }
    private var index: Int? { books.firstIndex { $0.persistentModelID == current.persistentModelID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("MORE IN \(series.title.uppercased())")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(Theme.secondary)
                if let index {
                    Text("\(index + 1) of \(books.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer()
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled((index ?? 0) <= 0)
                    .help("Previous book in series (⌘[)")
                Button { step(1) } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(index.map { $0 >= books.count - 1 } ?? true)
                    .help("Next book in series (⌘])")
            }
            .buttonStyle(CircleIconStyle())

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(books) { book in
                            tile(book).id(book.persistentModelID)
                        }
                        Button { showNewBook = true } label: { AddBookTile(label: "Add book in series", width: 70) }
                            .buttonStyle(.plain)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                }
                .onAppear { proxy.scrollTo(current.persistentModelID, anchor: .center) }
            }
        }
        .sheet(isPresented: $showNewBook) { BookEditor(series: series, nextSeriesNumber: nextNumber) }
    }

    private func step(_ offset: Int) {
        guard let index, books.indices.contains(index + offset) else { return }
        onSelect(books[index + offset])
    }

    private func tile(_ book: Book) -> some View {
        let isCurrent = book.persistentModelID == current.persistentModelID
        return Button { onSelect(book) } label: {
            VStack(spacing: 6) {
                CoverView(book: book, width: 70)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.accent, lineWidth: isCurrent ? 3 : 0))
                Text(book.seriesPositions.isEmpty ? "–" : book.seriesPositions.map { $0.formatted(.number.grouping(.never)) }.joined(separator: ", "))
                    .font(.system(size: 12, weight: isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.ink)
            }
        }
        .buttonStyle(.plain)
        .help(book.title)
        .accessibilityLabel(book.title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
