import SwiftUI
import SwiftData
import UniformTypeIdentifiers

private struct FocusSearchKey: FocusedValueKey {
    typealias Value = () -> Void
}

/// The scan action for whatever the window is showing: a book scan in the book library,
/// a record scan in the vinyl library. Drives the File ▸ Scan command.
struct ScanCommand {
    let title: String
    let perform: () -> Void
}

private struct ScanCommandKey: FocusedValueKey {
    typealias Value = ScanCommand
}

extension FocusedValues {
    var scanCommand: ScanCommand? {
        get { self[ScanCommandKey.self] }
        set { self[ScanCommandKey.self] = newValue }
    }

    /// Moves keyboard focus to the library search field.
    var focusSearch: (() -> Void)? {
        get { self[FocusSearchKey.self] }
        set { self[FocusSearchKey.self] = newValue }
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case home = "Home"
    case library = "Library"
    case series = "Series"
    case collections = "Collections"
    case authors = "Authors"
    case loans = "Loans"
    case stats = "Stats"
    case vinylHome = "Vinyl Home"
    case vinylCollection = "My Vinyl Collection"
    case vinylSmartCollections = "Smart Collections"
    case vinylLoans = "Loan"
    case vinylDashboard = "Dashboard"

    var id: String { rawValue }

    /// The sidebar group this section belongs to.
    var group: SidebarGroup {
        switch self {
        case .vinylHome, .vinylCollection, .vinylSmartCollections, .vinylLoans, .vinylDashboard: .vinyl
        default: .books
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .library: "books.vertical"
        case .series: "square.stack"
        case .collections: "sparkles.rectangle.stack"
        case .authors: "person.2"
        case .loans: "arrow.left.arrow.right"
        case .stats: "chart.bar"
        case .vinylHome: "house"
        case .vinylCollection: "music.note.list"
        case .vinylSmartCollections: "wand.and.stars"
        case .vinylLoans: "person.line.dotted.person"
        case .vinylDashboard: "waveform"
        }
    }
}

/// The top-level sidebar groups. Only one is expanded at a time.
enum SidebarGroup: String, CaseIterable, Identifiable {
    case books = "Book Library"
    case vinyl = "Vinyl"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .books: "books.vertical"
        case .vinyl: "opticaldisc"
        }
    }

    var sections: [AppSection] {
        switch self {
        case .books: [.home, .library, .series, .collections, .authors, .loans, .stats]
        case .vinyl: [.vinylHome, .vinylCollection, .vinylSmartCollections, .vinylLoans, .vinylDashboard]
        }
    }
}

private enum ActiveSheet: Identifiable {
    case scan
    case newBook(BookMetadata?)
    case newWishlistBook
    case newSeries
    case newCollection
    case importCSV(CSVTable, String)
    case newVinyl
    case scanVinyl
    case newVinylScanned(String)
    case newVinylWishlist
    case newVinylCollection

    var id: String {
        switch self {
        case .scanVinyl: "scanVinyl"
        case .newVinylScanned: "newVinylScanned"
        case .newVinyl: "newVinyl"
        case .newVinylWishlist: "newVinylWishlist"
        case .newVinylCollection: "newVinylCollection"
        case .importCSV: "importCSV"
        case .newCollection: "newCollection"
        case .scan: "scan"
        case .newBook: "newBook"
        case .newWishlistBook: "newWishlistBook"
        case .newSeries: "newSeries"
        }
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Book.title) private var books: [Book]
    @State private var duplicateBook: Book?
    /// A book or record to open once a section switch has finished (see `open(_:in:)`).
    /// Kept as a closure, not a type-erased value: the path needs the concrete `Book` / `VinylRecord`
    /// to find its navigation destination.
    @State private var pendingDetail: (() -> Void)?
    @State private var showEPUBImporter = false
    @State private var epubError: String?
    @State private var showCSVImporter = false
    @State private var csvError: String?
    @Query(sort: \Series.title) private var allSeries: [Series]
    @Query(sort: \VinylRecord.title) private var vinylRecords: [VinylRecord]

    @State private var section: AppSection = .home
    @State private var path = NavigationPath()
    @State private var search = ""
    @State private var sheet: ActiveSheet?
    @State private var arrival = BookArrival()
    /// Lives here, above the library and search results, so Select mode survives searching.
    @State private var selection = BookSelection()
    @State private var newGenreName = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: $section)
            Divider()
            VStack(spacing: 0) {
                searchBar
                NavigationStack(path: $path) {
                Group {
                    if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                        if section.group == .vinyl {
                            VinylSearchResultsView(query: search, records: vinylRecords)
                        } else {
                            SearchResultsView(query: search, books: books, series: allSeries)
                        }
                    } else {
                        sectionContent
                    }
                }
                .background(Theme.background)
                .navigationDestination(for: Book.self) { BookDetailView(book: $0) }
                .navigationDestination(for: Series.self) { SeriesDetailView(series: $0) }
                .navigationDestination(for: SmartCollection.self) { SmartCollectionDetailView(collection: $0) }
                .navigationDestination(for: AuthorRoute.self) { AuthorDetailView(name: $0.name) }
                .navigationDestination(for: ReadRoute.self) { EPUBReaderView(book: $0.book) }
                .navigationDestination(for: VinylRecord.self) { VinylDetailView(record: $0) }
                .navigationDestination(for: VinylSmartCollection.self) { VinylSmartCollectionDetailView(collection: $0) }
                }
                .toolbar { toolbarContent }
            }
            // Attached here, not next to the EPUB importer: two file importers on one view clash.
            .fileImporter(isPresented: $showCSVImporter, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
                openCSV(result)
            }
        }
        .background(Theme.background)
        .preferredColorScheme(.light)
        .frame(minWidth: 960, minHeight: 640)
        // Hide the window title ("BOOKS") shown in the title bar.
        .toolbar(removing: .title)
        .environment(arrival)
        .environment(selection)
        .coordinateSpace(.named("app"))
        .overlay { BookArrivalOverlay(arrival: arrival) }
        // Exposes "focus search" to the Edit menu command (⌘F), which works from anywhere in the window.
        .focusedSceneValue(\.focusSearch, { searchFocused = true })
        .focusedSceneValue(\.scanCommand, section.group == .vinyl
            ? ScanCommand(title: "Scan Record…") { sheet = .scanVinyl }
            : ScanCommand(title: "Scan Book…") { sheet = .scan })
        .onChange(of: search) {
            // Typing while on a book or author page returns to the results.
            if !path.isEmpty { path = NavigationPath() }
        }
        .onChange(of: path.count) {
            // Opening a series or author page (e.g. from search) leaves Select mode, which only exists on the list screens.
            if !path.isEmpty { selection.stop() }
        }
        .onChange(of: section) {
            path = NavigationPath()
            search = ""
            selection.stop()
            // A switch made to open a specific book or record: push it now the path has been reset.
            if let pendingDetail {
                pendingDetail()
                self.pendingDetail = nil
            }
        }
        .fileImporter(isPresented: $showEPUBImporter, allowedContentTypes: [.epub], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await importEPUBs(urls) }
        }
        // Asks for the name of a new genre chosen from a book's (or the selection's) Genres menu.
        .alert("New Genre", isPresented: Binding(get: { selection.genreTarget != nil }, set: { if !$0 { selection.genreTarget = nil } })) {
            TextField("Genre name", text: $newGenreName)
            Button("Add") {
                let name = newGenreName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, let targets = selection.genreTarget {
                    for book in targets where !book.genres.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                        book.genres.append(name)
                    }
                    selection.announce("Added “\(name)” to \(targets.count == 1 ? "“\(targets[0].title)”" : "\(targets.count) books")")
                }
                newGenreName = ""
                selection.genreTarget = nil
            }
            Button("Cancel", role: .cancel) { newGenreName = "" }
        } message: {
            Text("Add this genre to \(selection.genreTarget?.count ?? 0) selected \(selection.genreTarget?.count == 1 ? "book" : "books").")
        }
        // A scanned ISBN that is already in the library: warn instead of adding a second copy.
        .alert(duplicateBook?.isWishlist == true ? "Already on your wishlist" : "Already in your library",
               isPresented: Binding(get: { duplicateBook != nil }, set: { if !$0 { duplicateBook = nil } }),
               presenting: duplicateBook) { existing in
            Button("Show Book") {
                open(existing, in: .library)
                duplicateBook = nil
            }
            Button("Scan Again") {
                duplicateBook = nil
                // Defer so the alert finishes dismissing before the scan sheet appears.
                Task { @MainActor in sheet = .scan }
            }
        } message: { existing in
            Text("“\(existing.title)” has this ISBN, so adding it again would create an identical copy. A different edition has a different ISBN.")
        }
        .alert("Couldn't add EPUB", isPresented: Binding(get: { epubError != nil }, set: { if !$0 { epubError = nil } })) {
            Button("OK") { epubError = nil }
        } message: {
            Text(epubError ?? "")
        }
        .alert("Couldn't read CSV", isPresented: Binding(get: { csvError != nil }, set: { if !$0 { csvError = nil } })) {
            Button("OK") { csvError = nil }
        } message: {
            Text(csvError ?? "")
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .importCSV(let table, let fileName):
                BookCSVImportSheet(table: table, fileName: fileName) { _ in
                    section = .library
                    path = NavigationPath()
                    search = ""
                }
            case .scan:
                ScanSheet(findExisting: { isbn in
                    let key = BookLookupService.canonicalISBN(isbn)
                    return books.first { BookLookupService.canonicalISBN($0.isbn) == key }
                }, onDuplicate: { existing in
                    // Defer so the scan sheet finishes dismissing before the warning appears.
                    Task { @MainActor in duplicateBook = existing }
                }) { metadata, _ in
                    // Defer so the scan sheet finishes dismissing before the editor appears.
                    Task { @MainActor in self.sheet = .newBook(metadata) }
                }
            case .newBook(let metadata):
                BookEditor(prefill: metadata) { newBook in
                    // Show the new book flying onto the Home shelf.
                    section = .home
                    path = NavigationPath()
                    search = ""
                    arrival.start(newBook)
                } onScanNext: {
                    // Defer so this editor finishes dismissing before the scanner appears.
                    Task { @MainActor in self.sheet = .scan }
                }
            case .newWishlistBook:
                BookEditor(wishlist: true) { _ in
                    // Wishlist books live in the library, under the Wishlist filter.
                    section = .library
                    path = NavigationPath()
                    search = ""
                }
            case .newSeries:
                SeriesEditor(series: nil)
            case .newCollection:
                SmartCollectionEditor(collection: nil)
            case .newVinyl:
                VinylEditor { _ in showVinylCollection() }
            case .scanVinyl:
                VinylScanSheet { code in
                    // Defer so the scan sheet finishes dismissing before the next sheet appears.
                    Task { @MainActor in
                        // Leading zeros differ between UPC-A and EAN-13 spellings of the same code.
                        func key(_ code: String) -> String { String(code.filter(\.isNumber).drop { $0 == "0" }) }
                        if let existing = vinylRecords.first(where: { !$0.barcode.isEmpty && key($0.barcode) == key(code) }) {
                            open(existing, in: .vinylCollection)
                        } else {
                            self.sheet = .newVinylScanned(code)
                        }
                    }
                }
            case .newVinylScanned(let code):
                // Opens with the barcode filled in and the lookup already running.
                VinylEditor(scannedBarcode: code) { _ in
                    showVinylCollection()
                } onScanNext: {
                    // Defer so this editor finishes dismissing before the scanner appears.
                    Task { @MainActor in self.sheet = .scanVinyl }
                }
            case .newVinylWishlist:
                VinylEditor(wishlist: true) { _ in showVinylCollection() }
            case .newVinylCollection:
                VinylSmartCollectionEditor(collection: nil)
            }
        }
    }

    /// Shows the vinyl collection, e.g. after adding a record.
    private func showVinylCollection() {
        section = .vinylCollection
        path = NavigationPath()
        search = ""
    }

    /// Reads the chosen CSV file and opens the import sheet.
    private func openCSV(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            csvError = error.localizedDescription
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let table = CSVTable(data: data), !table.headers.isEmpty else {
                    csvError = "The file doesn't look like a CSV with a header row."
                    return
                }
                // Defer so the file panel finishes dismissing before the sheet appears.
                Task { @MainActor in sheet = .importCSV(table, url.lastPathComponent) }
            } catch {
                csvError = error.localizedDescription
            }
        }
    }

    /// Opens a book or record's page inside `target`. Switching sections resets the navigation path,
    /// so when the section changes the page is pushed afterwards (from `onChange(of: section)`).
    private func open(_ item: some Hashable, in target: AppSection) {
        if section == target {
            path = NavigationPath()
            path.append(item)
        } else {
            pendingDetail = { path.append(item) }
            section = target
        }
    }

    /// Creates a book for each chosen EPUB, filled in from the file's own metadata.
    private func importEPUBs(_ urls: [URL]) async {
        var failures: [String] = []
        var added: [Book] = []
        for url in urls {
            do {
                let epub = try await Task.detached(priority: .userInitiated) { try EPUBImport.read(from: url) }.value
                let book = Book()
                book.attach(epub)
                if book.title.isEmpty { book.title = url.deletingPathExtension().lastPathComponent }
                context.insert(book)
                added.append(book)
                Task { await AuthorStore.ensureAuthors(for: book, in: context) }
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if let first = added.first {
            section = .library
            path = NavigationPath()
            search = ""
            if added.count == 1 { path.append(first) }
        }
        if !failures.isEmpty { epubError = failures.joined(separator: "\n") }
    }

    /// Always-visible search field above the content; searches the whole library.
    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
            TextField(section.group == .vinyl ? "Search your records by title, artist, label, genre…" : "Search your library by title, author, series, genre…", text: $search)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($searchFocused)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Capsule().fill(Theme.panel))
        .overlay(Capsule().strokeBorder(Theme.ink.opacity(searchFocused ? 0.35 : 0.12)))
        .frame(maxWidth: 560)
        .padding(.horizontal, 40)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch section {
        case .home: HomeView(onScan: { sheet = .scan }, onAdd: { sheet = .newBook(nil) })
        case .library: LibraryView()
        case .series: SeriesListView()
        case .collections: SmartCollectionsView()
        case .authors: AuthorsView()
        case .loans: LoansView()
        case .stats: StatsView()
        case .vinylHome: VinylHomeView(onScan: { sheet = .scanVinyl }, onAdd: { sheet = .newVinyl })
        case .vinylCollection: VinylCollectionView(onAdd: { sheet = .newVinyl })
        case .vinylSmartCollections: VinylSmartCollectionsView()
        case .vinylLoans: VinylLoansView()
        case .vinylDashboard: VinylDashboardView()
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if section.group == .vinyl {
            ToolbarItemGroup {
                Menu {
                    Button("Scan Barcode…", systemImage: "barcode.viewfinder") { sheet = .scanVinyl }
                    Button("Add Record Manually…", systemImage: "square.and.pencil") { sheet = .newVinyl }
                        .keyboardShortcut("n")
                    Button("Add to Wishlist…", systemImage: "heart") { sheet = .newVinylWishlist }
                    Button("New Smart Collection…", systemImage: "sparkles.rectangle.stack") { sheet = .newVinylCollection }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        } else {
            bookToolbarContent
        }
    }

    @ToolbarContentBuilder
    private var bookToolbarContent: some ToolbarContent {
        ToolbarItemGroup {
            Menu {
                let rows = books.map(BookRow.init)
                ShareLink("Share as Text", item: LibraryExporter.text(rows))
                ShareLink("Share as CSV", item: LibraryCSV(rows: rows), preview: SharePreview("My Library.csv"))
                ShareLink("Share as PDF", item: LibraryPDF(rows: rows), preview: SharePreview("My Library.pdf"))
            } label: {
                Label("Share Library", systemImage: "square.and.arrow.up")
            }
            .disabled(books.isEmpty)

            Menu {
                Button("Scan ISBN…", systemImage: "barcode.viewfinder") { sheet = .scan }
                Button("Add Book Manually…", systemImage: "square.and.pencil") { sheet = .newBook(nil) }
                    .keyboardShortcut("n")
                Button("Add to Wishlist…", systemImage: "heart") { sheet = .newWishlistBook }
                Button("Add EPUB…", systemImage: "doc.badge.plus") { showEPUBImporter = true }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Import from CSV…", systemImage: "tablecells") { showCSVImporter = true }
                Button("New Series…", systemImage: "books.vertical") { sheet = .newSeries }
                Button("New Smart Collection…", systemImage: "sparkles.rectangle.stack") { sheet = .newCollection }
            } label: {
                Label("Add", systemImage: "plus")
            }
        }
    }
}

struct Sidebar: View {
    @Binding var selection: AppSection
    /// Remembered between launches.
    @AppStorage("sidebarExpanded") private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image("HeaderIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 36, height: 36)
                    .frame(width: 44)
                if isExpanded {
                    Text("Domus").font(Theme.serif(20, weight: .semibold)).lineLimit(1)
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Accordion: the group of the selected section is the one that is open.
            ForEach(SidebarGroup.allCases) { group in
                let isOpen = selection.group == group
                Button {
                    if !isOpen, let first = group.sections.first { selection = first }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: group.symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 44, height: 44)
                        if isExpanded {
                            Text(group.rawValue)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .rotationEffect(.degrees(isOpen ? 90 : 0))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(.trailing, isExpanded ? 14 : 0)
                    .frame(maxWidth: isExpanded ? .infinity : 44, alignment: .leading)
                    .foregroundStyle(Theme.ink)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(group.rawValue)
                .accessibilityLabel(group.rawValue)
                .accessibilityAddTraits(isOpen ? .isSelected : [])

                if isOpen {
                    ForEach(group.sections) { section in
                        Button { selection = section } label: {
                            HStack(spacing: 12) {
                                Image(systemName: section.symbol)
                                    .font(.system(size: 17))
                                    .frame(width: 44, height: 44)
                                if isExpanded {
                                    Text(section.rawValue)
                                        .font(.system(size: 14, weight: .medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(.trailing, isExpanded ? 14 : 0)
                            // Collapsed: exactly the icon's circle. Expanded: fill the sidebar width.
                            .frame(maxWidth: isExpanded ? .infinity : 44, alignment: .leading)
                            .foregroundStyle(selection == section ? Color.white : Theme.ink)
                            .background(Capsule().fill(selection == section ? Theme.accent : Color.clear))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help(section.rawValue)
                        .accessibilityLabel(section.rawValue)
                        .transition(.opacity)
                    }
                }
            }
            Spacer()

            Button { isExpanded.toggle() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 16))
                        .frame(width: 44, height: 44)
                    if isExpanded {
                        Text("Collapse").font(.system(size: 13)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .foregroundStyle(Theme.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(isExpanded ? "Collapse sidebar" : "Expand sidebar")
            .accessibilityLabel(isExpanded ? "Collapse sidebar" : "Expand sidebar")
            .padding(.bottom, 10)
        }
        // Collapsed, the sidebar must still be wider than the window's traffic-light buttons,
        // otherwise they spill over its divider. The extra padding keeps the 44pt icons centred.
        .padding(.horizontal, isExpanded ? 14 : 26)
        .frame(width: isExpanded ? 210 : 96, alignment: .leading)
        .background(Theme.panel.opacity(0.5))
        .animation(.easeInOut(duration: 0.2), value: isExpanded)
        .animation(.easeInOut(duration: 0.2), value: selection.group)
    }
}

struct SearchResultsView: View {
    let query: String
    let books: [Book]
    let series: [Series]

    var body: some View {
        let matchingBooks = books.filter { $0.matches(query) }
        let matchingSeries = series.filter { $0.title.localizedStandardContains(query) }

        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Text("Results for “\(query)”").font(Theme.serif(32))

                if matchingBooks.isEmpty && matchingSeries.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
                if !matchingSeries.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Series").font(Theme.serif(22))
                        ForEach(matchingSeries) { series in
                            NavigationLink(value: series) { SeriesRow(series: series) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                if !matchingBooks.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Books").font(Theme.serif(22))
                        BookGrid(books: matchingBooks)
                    }
                }
            }
            .padding(40)
        }
        .selectionSupport(matchingBooks)
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Book.self, Series.self, Author.self, SmartCollection.self, Shelf.self, VinylRecord.self, VinylSmartCollection.self], inMemory: true)
}
