import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

/// Sheet for adding a new book or editing an existing one.
struct BookEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Series.title) private var allSeries: [Series]
    @Query private var allBooks: [Book]

    let book: Book?
    private let shouldFetchCover: Bool
    /// Called with the newly created book (not when editing an existing one).
    private let onSaved: ((Book) -> Void)?
    /// When set (and the editor is adding a book), an "Add & Scan Next" button saves the book and then calls this.
    private let onScanNext: (() -> Void)?
    /// Set when the editor was opened from a series page, so the book joins that series.
    private var startSeries: Series?
    private var startNumber: Double?

    @State private var title = ""
    @State private var authors = ""
    @State private var isbn = ""
    @State private var publisher = ""
    @State private var language = ""
    @State private var summary = ""
    @State private var year: Int?
    @State private var pageCount: Int?
    @State private var genres: [String] = []
    @State private var newGenre = ""
    @State private var seriesTitle = ""
    @State private var seriesNumbers: [Double] = []
    @State private var coverData: Data?
    @State private var coverURL: URL?
    /// A book that is wanted but not owned yet.
    @State private var isWishlist = false

    @State private var isLookingUp = false
    @State private var isFetchingCover = false
    @State private var coverChoices: [BookLookupService.CoverCandidate] = []
    @State private var showCoverChooser = false
    @State private var statusMessage: String?
    @State private var showImporter = false
    @State private var showCoverScanner = false
    @State private var showSearch = false
    @State private var confirmDuplicate = false
    /// Key monitor that lets ⌘V paste a cover when no text field is being edited.
    @State private var pasteMonitor: Any?
    /// Remembers which button was pressed while the duplicate confirmation is showing.
    @State private var scanNextAfterSave = false

    init(book: Book? = nil, prefill: BookMetadata? = nil, series: Series? = nil, nextSeriesNumber: Double? = nil, wishlist: Bool = false, onSaved: ((Book) -> Void)? = nil, onScanNext: (() -> Void)? = nil) {
        self.book = book
        self.onSaved = onSaved
        self.onScanNext = onScanNext
        shouldFetchCover = book == nil && prefill != nil
        _isWishlist = State(initialValue: book?.isWishlist ?? wishlist)
        if let book {
            _title = State(initialValue: book.title)
            _authors = State(initialValue: book.authorsText)
            _isbn = State(initialValue: book.isbn)
            _publisher = State(initialValue: book.publisher)
            _language = State(initialValue: book.language)
            _summary = State(initialValue: book.summary)
            _year = State(initialValue: book.publishedYear)
            _pageCount = State(initialValue: book.pageCount)
            _genres = State(initialValue: book.genres)
            _seriesTitle = State(initialValue: book.series?.title ?? "")
            _seriesNumbers = State(initialValue: book.seriesPositions)
            _coverData = State(initialValue: book.coverData)
        } else if let prefill {
            _title = State(initialValue: prefill.title)
            _authors = State(initialValue: prefill.authors.joined(separator: ", "))
            _isbn = State(initialValue: prefill.isbn)
            _publisher = State(initialValue: prefill.publisher)
            _language = State(initialValue: prefill.language)
            _summary = State(initialValue: prefill.summary)
            _year = State(initialValue: prefill.year)
            _pageCount = State(initialValue: prefill.pageCount)
            _coverURL = State(initialValue: prefill.coverURL)
        }
        // Adding from within a series: start with the series (and its authors) filled in.
        if book == nil, let series {
            startSeries = series
            startNumber = nextSeriesNumber
            _seriesTitle = State(initialValue: series.title)
            _seriesNumbers = State(initialValue: nextSeriesNumber.map { [$0] } ?? [])
            if prefill == nil { _authors = State(initialValue: series.authorsSummary) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 28) {
                coverColumn
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        bookSection
                        seriesSection
                        genresSection
                        descriptionSection
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 4)
                }
            }
            .padding(24)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if !canSave {
                    Text("Add a title to save this book.").font(.callout).foregroundStyle(.secondary)
                }
                if book == nil, onScanNext != nil {
                    Button("Add & Scan Next") { attemptSave(scanNext: true) }
                        .buttonStyle(PillButtonStyle(filled: false))
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!canSave)
                }
                Button(book == nil ? (isWishlist ? "Add to Wishlist" : "Add Book") : "Save") { attemptSave(scanNext: false) }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding()
        }
        .frame(width: 900, height: 600)
        .confirmationDialog("This book is already in your library", isPresented: $confirmDuplicate, titleVisibility: .visible) {
            Button("Add Anyway") { save(scanNext: scanNextAfterSave) }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let existing = existingDuplicate {
                Text("“\(existing.title)” is already \(existing.isWishlist ? "on your wishlist" : "in your library"). Add it again only if you really want a second copy.")
            }
        }
        .sheet(isPresented: $showCoverChooser) {
            CoverChooser(candidates: coverChoices) { choice in
                apply(choice)
                showCoverChooser = false
            } onCancel: {
                showCoverChooser = false
            }
        }
        .sheet(isPresented: $showSearch) {
            BookSearchSheet(title: title, author: authors.components(separatedBy: ",").first ?? "") { result in
                showSearch = false
                Task { await applySearchResult(result) }
            } onCancel: {
                showSearch = false
            }
        }
        .sheet(isPresented: $showCoverScanner) {
            ScanSheet { metadata, found in
                Task { await applyScanned(metadata, found: found) }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), let normalized = ImageTools.normalized(data) {
                coverData = normalized
            } else {
                statusMessage = "That file couldn't be read as an image."
            }
        }
        .onAppear { installPasteMonitor() }
        .onDisappear {
            if let pasteMonitor { NSEvent.removeMonitor(pasteMonitor) }
            pasteMonitor = nil
        }
        .onAppear {
            // Safety net: make sure a book added from a series page starts out in that series,
            // even if the initial state was lost (e.g. for a series with no books yet).
            if book == nil, let startSeries, seriesTitle.isEmpty {
                seriesTitle = startSeries.title
                if seriesNumbers.isEmpty, let startNumber { seriesNumbers = [startNumber] }
                if authors.isEmpty { authors = startSeries.authorsSummary }
            }
        }
        .task {
            if shouldFetchCover, coverData == nil {
                var metadata = BookMetadata(isbn: isbn)
                metadata.coverURL = coverURL
                isFetchingCover = true
                defer { isFetchingCover = false }
                coverData = await BookLookupService.cover(for: metadata)
            }
        }
    }

    private var coverColumn: some View {
        VStack(spacing: 14) {
            CoverView(book: previewBook, width: 150)
                .overlay {
                    if isFetchingCover {
                        ZStack {
                            RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.35))
                            ProgressView().controlSize(.large).tint(.white)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.15), value: isFetchingCover)
            VStack(spacing: 8) {
                Button("Choose Image…") { showImporter = true }
                Button("Paste Image") { pasteImage() }
                Button("Scan Cover…") { showCoverScanner = true }
                Button("Fetch from ISBN") { Task { await fetchCover() } }
                    .disabled(!BookLookupService.isValidISBN(isbn) || isFetchingCover)
                Button("Remove Cover", role: .destructive) { coverData = nil }
                    .disabled(coverData == nil)
            }
            .frame(maxWidth: .infinity)
            .controlSize(.regular)
            Spacer(minLength: 0)
        }
        .frame(width: 170)
    }

    /// A small caption above a control.
    private func labeled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(.secondary)
    }

    private var bookSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Book")
            Toggle("Wishlist: I don't own this book yet", isOn: $isWishlist)
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow {
                    labeled("Title") {
                        HStack(spacing: 8) {
                            TextField("Title", text: $title, prompt: Text("Title"))
                            Button("Search Online…") { showSearch = true }
                        }
                    }
                    .gridCellColumns(3)
                    labeled("Language") { TextField("Language", text: $language) }
                }
                GridRow {
                    labeled("Authors (comma separated)") { TextField("Authors", text: $authors) }
                        .gridCellColumns(2)
                    labeled("Publisher") { TextField("Publisher", text: $publisher) }
                        .gridCellColumns(2)
                }
                GridRow {
                    labeled("ISBN") {
                        HStack(spacing: 8) {
                            TextField("ISBN", text: $isbn)
                            Button {
                                Task { await lookup() }
                            } label: {
                                if isLookingUp { ProgressView().controlSize(.small) } else { Text("Look Up") }
                            }
                            .disabled(!BookLookupService.isValidISBN(isbn) || isLookingUp)
                        }
                    }
                    .gridCellColumns(2)
                    labeled("Year") { TextField("Year", value: $year, format: .number.grouping(.never)) }
                    labeled("Pages") { TextField("Pages", value: $pageCount, format: .number) }
                }
            }
            .textFieldStyle(.roundedBorder)
            if let existing = existingDuplicate {
                duplicateWarning(existing)
            }
            if let statusMessage {
                Text(statusMessage).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    /// A book already in the library that this new one would duplicate, or nil.
    /// Different editions are fine: two books with different ISBNs are never duplicates. Without an
    /// ISBN on both sides, the same title and author count as a duplicate unless the publisher or
    /// year shows it's another edition. Only checked when adding, so existing books aren't nagged.
    private var existingDuplicate: Book? {
        guard book == nil else { return nil }
        let newTitle = BookCSVImporter.fold(title)
        guard !newTitle.isEmpty else { return nil }
        let newISBN = BookLookupService.canonicalISBN(isbn)
        let newPublisher = BookCSVImporter.fold(publisher)

        return allBooks.first { other in
            let otherISBN = BookLookupService.canonicalISBN(other.isbn)
            if !newISBN.isEmpty, !otherISBN.isEmpty { return newISBN == otherISBN }
            guard BookCSVImporter.fold(other.title) == newTitle,
                  BookCSVImporter.sameAuthors(other.authorsText, authors) else { return false }
            let otherPublisher = BookCSVImporter.fold(other.publisher)
            if !newPublisher.isEmpty, !otherPublisher.isEmpty, newPublisher != otherPublisher { return false }
            if let year, let otherYear = other.publishedYear, year != otherYear { return false }
            return true
        }
    }

    private func duplicateWarning(_ existing: Book) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(existing.isWishlist ? "This book is already on your wishlist" : "This book is already in your library")
                    .font(.callout.weight(.semibold))
                Text("“\(existing.title)”" + (existing.authorsText.isEmpty ? "" : " by \(existing.authorsText)")
                     + ". A different edition (different ISBN) is fine.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.4)))
    }

    private var seriesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Series")
            VStack(alignment: .leading, spacing: 14) {
                labeled("Series title") {
                    HStack(spacing: 8) {
                        TextField("Series title", text: $seriesTitle)
                            .textFieldStyle(.roundedBorder)
                        if !allSeries.isEmpty {
                            Menu("Existing") {
                                ForEach(allSeries) { series in
                                    Button(series.title) { seriesTitle = series.title }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }
                .frame(maxWidth: 360, alignment: .leading)
                SeriesNumberPicker(numbers: $seriesNumbers)
            }
        }
    }

    /// Genres already used by other books, offered as quick picks.
    private var suggestedGenres: [String] {
        let used = Set(genres.map { $0.lowercased() })
        let all = Set(allBooks.flatMap(\.genres))
        return all.filter { !used.contains($0.lowercased()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Adds each comma-separated name in the field as a chip, skipping duplicates.
    private func commitGenres() {
        for name in newGenre.split(separator: ",") {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !genres.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            genres.append(trimmed)
        }
        newGenre = ""
    }

    private var genresSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Genres")
            if !genres.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(genres, id: \.self) { genre in
                        GenreChip(text: genre) { genres.removeAll { $0 == genre } }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Add a genre", text: $newGenre)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commitGenres)
                    .onChange(of: newGenre) { _, value in
                        if value.contains(",") { commitGenres() }
                    }
                    .frame(maxWidth: 260)
                Button("Add", action: commitGenres)
                    .disabled(newGenre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !suggestedGenres.isEmpty {
                    Menu("Existing") {
                        ForEach(suggestedGenres, id: \.self) { genre in
                            Button(genre) { genres.append(genre) }
                        }
                    }
                    .fixedSize()
                }
            }
            if !matchingGenres.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(matchingGenres, id: \.self) { genre in
                        Button(genre) { addExistingGenre(genre) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    /// Existing genres matching what the user has typed so far (case/diacritic-insensitive).
    private var matchingGenres: [String] {
        let query = newGenre.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return suggestedGenres
            .filter { $0.localizedStandardContains(query) }
            .prefix(8)
            .map { $0 }
    }

    private func addExistingGenre(_ genre: String) {
        genres.append(genre)
        newGenre = ""
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Description")
            TextEditor(text: $summary)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 110)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)))
        }
    }

    /// A transient, uninserted book used only to render the cover preview.
    private var previewBook: Book {
        let preview = Book(title: title)
        preview.authorsText = authors
        preview.coverData = coverData
        return preview
    }

    // MARK: - Actions

    private func lookup() async {
        isLookingUp = true
        defer { isLookingUp = false }
        do {
            // Tell the service what we already have so it only requests what's missing.
            var known = BookMetadata(isbn: isbn)
            known.title = title
            known.authors = authors.isEmpty ? [] : [authors]
            known.publisher = publisher
            known.language = language
            known.summary = summary
            known.year = year
            known.pageCount = pageCount
            if !known.hasGaps(needsCover: coverData == nil) {
                statusMessage = "Nothing to look up: all details are already filled in."
                return
            }
            guard let metadata = try await BookLookupService.lookup(isbn: isbn, known: known, needsCover: coverData == nil) else {
                statusMessage = "No match found for this ISBN."
                return
            }
            if title.isEmpty { title = metadata.title }
            if authors.isEmpty { authors = metadata.authors.joined(separator: ", ") }
            if publisher.isEmpty { publisher = metadata.publisher }
            if language.isEmpty { language = metadata.language }
            if summary.isEmpty { summary = metadata.summary }
            if year == nil { year = metadata.year }
            if pageCount == nil { pageCount = metadata.pageCount }
            if coverData == nil {
                isFetchingCover = true
                defer { isFetchingCover = false }
                coverData = await BookLookupService.cover(for: metadata)
            }
            statusMessage = "Filled in the missing details."
        } catch {
            statusMessage = "Lookup failed: \(error.localizedDescription)"
        }
    }

    /// Applies a book picked from the title/author search. The user chose it explicitly, so title,
    /// authors and ISBN are replaced; everything else only fills in what's still empty.
    private func applySearchResult(_ result: BookLookupService.SearchResult) async {
        title = result.title
        if !result.authors.isEmpty { authors = result.authors.joined(separator: ", ") }
        if !result.isbn.isEmpty { isbn = result.isbn }
        if publisher.isEmpty { publisher = result.publisher }
        if year == nil { year = result.year }
        if pageCount == nil { pageCount = result.pageCount }

        // Use the cover the user just saw and picked in the results, replacing any cover already set:
        // an earlier scan or lookup can have left a wrong image (e.g. a page from inside the book).
        // The ISBN lookup below can come back with a "image not available" placeholder, and it would
        // only run if no cover is set yet.
        if let url = result.largeCoverURL {
            isFetchingCover = true
            defer { isFetchingCover = false }
            var coverOnly = BookMetadata()
            coverOnly.coverURL = url
            if let picked = await BookLookupService.cover(for: coverOnly) { coverData = picked }
        }

        // With an ISBN, the normal lookup fills in the rest (summary, language, and a cover if still missing).
        if BookLookupService.isValidISBN(isbn) { await lookup() } else { statusMessage = "Filled in the details. This book has no ISBN." }
    }

    /// Uses the ISBN scanned from the barcode to fill in missing details and replace the cover.
    private func applyScanned(_ metadata: BookMetadata, found: Bool) async {
        isbn = metadata.isbn
        guard found else {
            statusMessage = "No match found for this ISBN."
            return
        }
        if title.isEmpty { title = metadata.title }
        if authors.isEmpty { authors = metadata.authors.joined(separator: ", ") }
        if publisher.isEmpty { publisher = metadata.publisher }
        if language.isEmpty { language = metadata.language }
        if summary.isEmpty { summary = metadata.summary }
        if year == nil { year = metadata.year }
        if pageCount == nil { pageCount = metadata.pageCount }
        isFetchingCover = true
        defer { isFetchingCover = false }
        if let cover = await BookLookupService.cover(for: metadata) {
            coverData = cover
            statusMessage = nil
        } else {
            statusMessage = "Filled in the details, but no cover was found."
        }
    }

    /// Fetches every available cover and lets the user pick one (applied directly if only one exists).
    private func fetchCover() async {
        isFetchingCover = true
        defer { isFetchingCover = false }
        let candidates = await BookLookupService.coverCandidates(for: BookMetadata(isbn: isbn))
        switch candidates.count {
        case 0:
            statusMessage = "No cover found for this ISBN."
        case 1:
            apply(candidates[0])
        default:
            coverChoices = candidates
            showCoverChooser = true
        }
    }

    private func apply(_ candidate: BookLookupService.CoverCandidate) {
        coverData = ImageTools.normalized(candidate.data) ?? candidate.data
        statusMessage = nil
    }

    /// Makes ⌘V paste the clipboard image as the cover, but only when it can't mean anything else:
    /// no text field is being edited, none of this editor's own sheets is open, and the clipboard
    /// really holds an image. In every other case the key press goes through untouched.
    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "v",
                  event.window === NSApp.keyWindow,
                  !(event.window?.firstResponder is NSText),
                  !showSearch, !showCoverChooser, !showCoverScanner, !showImporter,
                  let pasteboard = Optional(NSPasteboard.general),
                  pasteboard.data(forType: .png) != nil || pasteboard.data(forType: .tiff) != nil else { return event }
            pasteImage()
            return nil
        }
    }

    private func pasteImage() {
        let pasteboard = NSPasteboard.general
        let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
        if let data, let normalized = ImageTools.normalized(data) {
            coverData = normalized
        } else {
            statusMessage = "There's no image on the clipboard."
        }
    }

    private var canSave: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Saves right away, or asks first when the book is already in the library.
    private func attemptSave(scanNext: Bool) {
        if existingDuplicate != nil {
            scanNextAfterSave = scanNext
            confirmDuplicate = true
        } else {
            save(scanNext: scanNext)
        }
    }

    private func save(scanNext: Bool = false) {
        let target = book ?? Book()
        if book == nil { context.insert(target) }

        target.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        target.authorsText = authors.trimmingCharacters(in: .whitespacesAndNewlines)
        target.isbn = BookLookupService.normalize(isbn)
        target.publisher = publisher
        target.language = language
        target.summary = summary
        target.publishedYear = year
        target.pageCount = pageCount
        target.coverData = coverData
        // Getting a wishlist book through the editor counts as acquiring it.
        if target.isWishlist && !isWishlist { target.markOwned() } else { target.isWishlist = isWishlist }
        commitGenres()
        target.genres = genres

        let seriesName = seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if seriesName.isEmpty {
            target.series = nil
            target.seriesPositions = []
        } else {
            let existing = allSeries.first { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(seriesName) == .orderedSame }
            let series = existing ?? Series(title: seriesName)
            if existing == nil { context.insert(series) }
            target.series = series
            target.seriesPositions = seriesNumbers
        }
        // Look up author info in the background; the book page shows it once it arrives.
        Task { await AuthorStore.ensureAuthors(for: target, in: context) }
        if book == nil { onSaved?(target) }
        dismiss()
        if scanNext { onScanNext?() }
    }
}

/// Chips for volumes 1–10 plus a field for anything else (e.g. 0.5 or 11).
/// Several can be selected when one book collects multiple volumes; tapping a selected chip clears it.
private struct SeriesNumberPicker: View {
    @Binding var numbers: [Double]
    @State private var other: Double?

    /// Selected values outside 1–10, shown as extra chips so they can be removed.
    private var customValues: [Double] {
        numbers.filter { $0 < 1 || $0 > 10 || $0 != $0.rounded() }.sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Number in series (select several if the book collects multiple volumes)")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(1...10, id: \.self) { value in
                    chip(Double(value))
                }
                ForEach(customValues, id: \.self) { value in
                    chip(value)
                }
                Spacer(minLength: 8)
                TextField("Other", value: $other, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .onSubmit {
                        if let other, !numbers.contains(other) { numbers.append(other) }
                        other = nil
                    }
            }
        }
    }

    private func chip(_ value: Double) -> some View {
        let selected = numbers.contains(value)
        let label = value.formatted(.number.grouping(.never))
        return Button {
            if selected {
                numbers.removeAll { $0 == value }
            } else {
                numbers.append(value)
            }
        } label: {
            Text(label)
                .font(.callout.weight(.medium))
                .frame(minWidth: 22)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .background(Capsule().fill(selected ? Theme.accent : Theme.ink.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Book \(label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Finds a book by title and/or author, for when there is no ISBN to look up.
private struct BookSearchSheet: View {
    @State private var title: String
    @State private var author: String
    @State private var results: [BookLookupService.SearchResult] = []
    @State private var isSearching = false
    @State private var message: String?
    let onSelect: (BookLookupService.SearchResult) -> Void
    let onCancel: () -> Void

    init(title: String, author: String,
         onSelect: @escaping (BookLookupService.SearchResult) -> Void, onCancel: @escaping () -> Void) {
        _title = State(initialValue: title)
        _author = State(initialValue: author)
        self.onSelect = onSelect
        self.onCancel = onCancel
    }

    private var canSearch: Bool {
        !(title + author).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSearching
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Search for a book").font(Theme.serif(22, weight: .semibold))
            HStack(spacing: 8) {
                TextField("Title", text: $title).onSubmit { Task { await search() } }
                TextField("Author (optional)", text: $author).onSubmit { Task { await search() } }
                Button {
                    Task { await search() }
                } label: {
                    if isSearching { ProgressView().controlSize(.small) } else { Text("Search") }
                }
                .disabled(!canSearch)
            }
            .textFieldStyle(.roundedBorder)

            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            List(results) { result in
                Button { onSelect(result) } label: { row(result) }
                    .buttonStyle(.plain)
            }
            .listStyle(.inset)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 640, height: 560)
        .task { if canSearch { await search() } }
    }

    private func row(_ result: BookLookupService.SearchResult) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: result.coverURL) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Color.secondary.opacity(0.15)
            }
            .frame(width: 40, height: 58)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).font(.headline).lineLimit(2)
                Text(result.authors.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
                let details = [result.year.map { String($0) }, result.publisher.isEmpty ? nil : result.publisher,
                               result.isbn.isEmpty ? "No ISBN" : "ISBN \(result.isbn)"].compactMap { $0 }
                Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private func search() async {
        isSearching = true
        message = nil
        defer { isSearching = false }
        do {
            results = try await BookLookupService.search(title: title, author: author)
            if results.isEmpty { message = "No books found. Try fewer words or just the author's surname." }
        } catch {
            results = []
            message = "Search failed: \(error.localizedDescription)"
        }
    }
}

/// Grid of fetched covers; clicking one selects it.
private struct CoverChooser: View {
    let candidates: [BookLookupService.CoverCandidate]
    let onSelect: (BookLookupService.CoverCandidate) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose a cover").font(Theme.serif(22, weight: .semibold))
            Text("Covers marked “Other edition” belong to a different edition of the same book.")
                .font(.callout)
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20, alignment: .top)], spacing: 20) {
                    ForEach(candidates) { candidate in
                        Button { onSelect(candidate) } label: { tile(candidate) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(4)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 640, height: 520)
    }

    private func tile(_ candidate: BookLookupService.CoverCandidate) -> some View {
        VStack(spacing: 8) {
            Group {
                if let image = NSImage(data: candidate.data) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .frame(width: 140, height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            VStack(spacing: 2) {
                Text(candidate.isExactEdition ? "This edition" : "Other edition")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(candidate.isExactEdition ? Theme.accent : Theme.ink)
                Text("\(candidate.source) · \(candidate.width)×\(candidate.height)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}
