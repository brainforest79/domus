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
    @Environment(\.modelContext) private var context

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 28, alignment: .top)], alignment: .leading, spacing: 34) {
            ForEach(books) { book in
                NavigationLink(value: book) {
                    BookCard(book: book)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(book.isReading ? "Stop Reading" : "Start Reading") { book.setReading(!book.isReading) }
                    Button(book.isRead ? "Mark as Unread" : "Mark as Read") { book.setRead(!book.isRead) }
                    Button(book.isDNF ? "Remove DNF" : "Did Not Finish") { book.setDNF(!book.isDNF) }
                    Divider()
                    Button("Delete", role: .destructive) { context.delete(book) }
                }
            }
        }
    }
}

enum ReadFilter: String, CaseIterable, Identifiable {
    case all = "All", reading = "Reading", unread = "Unread", read = "Read", dnf = "DNF"
    var id: String { rawValue }
}

enum BookSort: String, CaseIterable, Identifiable {
    case title = "Title", author = "Author", recent = "Recently Added"
    var id: String { rawValue }
}

struct LibraryView: View {
    @Query(sort: \Book.title) private var books: [Book]
    @State private var filter: ReadFilter = .all
    @State private var sort: BookSort = .title

    private var visibleBooks: [Book] {
        let filtered = books.filter {
            switch filter {
            case .all: true
            case .reading: $0.isReading
            case .read: $0.isRead
            case .dnf: $0.isDNF
            case .unread: !$0.isRead && !$0.isReading && !$0.isDNF
            }
        }
        switch sort {
        case .title: return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author: return filtered.sorted { $0.authorsText.localizedStandardCompare($1.authorsText) == .orderedAscending }
        case .recent: return filtered.sorted { $0.dateAdded > $1.dateAdded }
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
                        .frame(width: 340)
                        Picker("Sort", selection: $sort) {
                            ForEach(BookSort.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .frame(width: 190)
                    }
                    .fixedSize()
                }

                if books.isEmpty {
                    EmptyLibraryView()
                } else {
                    BookGrid(books: visibleBooks)
                }
            }
            .padding(40)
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
    @State private var confirmDelete = false
    @State private var showEPUBImporter = false
    @State private var epubError: String?

    var body: some View {
        ScrollView {
            ZStack(alignment: .top) {
                // Two-tone backdrop: darker hero band on top, lighter panel the cover overlaps.
                VStack(spacing: 0) {
                    Theme.background.frame(height: heroHeight)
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
                    .frame(height: heroHeight - 50, alignment: .topLeading)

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
                if let dateRead = book.dateRead { detail("Finished", dateRead.formatted(date: .abbreviated, time: .omitted)) }
                    }
                    .frame(width: 240, alignment: .leading)
                }

                AuthorCards(book: book)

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

            ShareLink(item: shareText) {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(CircleIconStyle())
        }
        .padding(.top, 6)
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
                TextField(status.friendPrompt, text: $friend)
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
                        book.loanFriend = friend.trimmingCharacters(in: .whitespaces)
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
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                }
                .onAppear { proxy.scrollTo(current.persistentModelID, anchor: .center) }
            }
        }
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
                Text(book.seriesPosition.map { $0.formatted(.number.grouping(.never)) } ?? "–")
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
