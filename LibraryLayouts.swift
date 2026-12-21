import SwiftUI
import SwiftData

/// Ways of presenting the library. `covers` is the original grid and the default.
enum LibraryLayout: String, CaseIterable, Identifiable {
    case covers = "Covers"
    case compact = "Compact"
    case list = "List"
    case spines = "Spines"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .covers: "square.grid.2x2"
        case .compact: "square.grid.3x3"
        case .list: "list.bullet"
        case .spines: "books.vertical"
        }
    }
}

/// Which books are selected while the library is in "Select" mode. Injected by `LibraryView`;
/// outside of it (series pages, search results) no selection exists and books open normally.
@Observable
final class BookSelection {
    var isSelecting = false
    var ids: Set<PersistentIdentifier> = []
    /// Books waiting for the user to confirm a bulk delete.
    var pendingDelete: [Book]?
    /// Books waiting for the user to type the name of a new genre to give them.
    var genreTarget: [Book]?
    /// Brief confirmation shown after an action; clears itself.
    var message: String?
    private var messageTask: Task<Void, Never>?

    func announce(_ text: String) {
        message = text
        messageTask?.cancel()
        messageTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            message = nil
        }
    }

    func contains(_ book: Book) -> Bool { ids.contains(book.persistentModelID) }

    func toggle(_ book: Book) {
        if !ids.insert(book.persistentModelID).inserted { ids.remove(book.persistentModelID) }
    }

    func stop() {
        isSelecting = false
        ids = []
    }
}

/// The actions available for one or several books. Used by the right-click menu and the selection bar.
struct BookActionMenu: View {
    let books: [Book]
    /// Called after a single book is marked as read, to offer a rating and review.
    var onFinished: (Book) -> Void = { _ in }
    let onDelete: ([Book]) -> Void
    /// Called with a short confirmation (e.g. "Added 3 books to “Classics”") after an action is performed.
    var onPerformed: (String) -> Void = { _ in }
    /// When set, the Genres menu offers "New Genre…" and calls this so the host can ask for the name.
    var onNewGenre: (([Book]) -> Void)?
    @Query(sort: \Shelf.name) private var shelves: [Shelf]
    @Query private var allBooks: [Book]

    /// Every genre in the library, deduplicated case-insensitively and sorted.
    private var allGenres: [String] {
        var seen = Set<String>()
        return allBooks.flatMap(\.genres)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func has(_ book: Book, genre: String) -> Bool {
        book.genres.contains { $0.caseInsensitiveCompare(genre) == .orderedSame }
    }

    /// "“Dune”" for one book, "3 books" for several.
    private func subject(_ list: [Book]) -> String {
        list.count == 1 ? "“\(list[0].title)”" : "\(list.count) books"
    }

    var body: some View {
        let owned = books.filter { !$0.isWishlist }
        let wished = books.filter(\.isWishlist)
        if !wished.isEmpty {
            Button(wished.count == 1 ? "I Own This Now" : "I Own These Now") {
                wished.forEach { $0.markOwned() }
                onPerformed("Moved \(subject(wished)) to your library")
            }
        }
        if !owned.isEmpty {
            let allReading = owned.allSatisfy(\.isReading)
            let allRead = owned.allSatisfy(\.isRead)
            let allDNF = owned.allSatisfy(\.isDNF)
            Button(allReading ? "Stop Reading" : "Start Reading") {
                owned.forEach { $0.setReading(!allReading) }
                onPerformed(allReading ? "Stopped reading \(subject(owned))" : "Started reading \(subject(owned))")
            }
            Button(allRead ? "Mark as Unread" : "Mark as Read") {
                owned.forEach { $0.setRead(!allRead) }
                if !allRead, owned.count == 1 { onFinished(owned[0]) }
                onPerformed("Marked \(subject(owned)) as \(allRead ? "unread" : "read")")
            }
            Button(allDNF ? "Remove DNF" : "Did Not Finish") {
                owned.forEach { $0.setDNF(!allDNF) }
                onPerformed(allDNF ? "Removed DNF from \(subject(owned))" : "Marked \(subject(owned)) as did not finish")
            }
        }
        Divider()
        Menu("Add to Shelf") {
            if shelves.isEmpty {
                Text("No shelves yet")
            }
            ForEach(shelves) { shelf in
                let onShelf = books.allSatisfy { book in shelf.books.contains { $0.persistentModelID == book.persistentModelID } }
                Button {
                    if onShelf {
                        let ids = Set(books.map(\.persistentModelID))
                        shelf.books.removeAll { ids.contains($0.persistentModelID) }
                        onPerformed("Removed \(subject(books)) from “\(shelf.name)”")
                    } else {
                        for book in books where !shelf.books.contains(where: { $0.persistentModelID == book.persistentModelID }) {
                            shelf.books.append(book)
                        }
                        onPerformed("Added \(subject(books)) to “\(shelf.name)”")
                    }
                } label: {
                    if onShelf { Label(shelf.name, systemImage: "checkmark") } else { Text(shelf.name) }
                }
            }
        }
        Menu("Genres") {
            if let onNewGenre {
                Button("New Genre…") { onNewGenre(books) }
                if !allGenres.isEmpty { Divider() }
            }
            ForEach(allGenres, id: \.self) { genre in
                let allHave = books.allSatisfy { has($0, genre: genre) }
                Button {
                    if allHave {
                        for book in books { book.genres.removeAll { $0.caseInsensitiveCompare(genre) == .orderedSame } }
                        onPerformed("Removed “\(genre)” from \(subject(books))")
                    } else {
                        for book in books where !has(book, genre: genre) { book.genres.append(genre) }
                        onPerformed("Added “\(genre)” to \(subject(books))")
                    }
                } label: {
                    if allHave { Label(genre, systemImage: "checkmark") } else { Text(genre) }
                }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { onDelete(books) }
    }
}

/// Adds everything Select mode needs to a screen listing books: the pinned selection bar, the
/// confirmation toast, the bulk-delete confirmation and the rating sheet. Used by the library and
/// by search results, so Select mode survives searching.
struct SelectionSupport: ViewModifier {
    /// The books on screen, for "Select All".
    let visibleBooks: [Book]
    @Environment(BookSelection.self) private var selection
    @Environment(\.modelContext) private var context
    @State private var finishedBook: Book?

    private var bar: some View {
        let chosen = selection.ids.compactMap { context.model(for: $0) as? Book }
        return HStack(spacing: 14) {
            Text(chosen.isEmpty ? "Click books to select them" : "\(chosen.count) selected")
                .font(.system(size: 13, weight: .medium))
            Button("Select All") { selection.ids = Set(visibleBooks.map(\.persistentModelID)) }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
            Button("Clear") { selection.ids = [] }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
                .disabled(chosen.isEmpty)
            Spacer()
            Menu("Actions") {
                BookActionMenu(books: chosen, onFinished: { finishedBook = $0 },
                               onDelete: { selection.pendingDelete = $0 },
                               onPerformed: { selection.announce($0) },
                               onNewGenre: { selection.genreTarget = $0 })
            }
            .fixedSize()
            .disabled(chosen.isEmpty)
            Button("Done") { selection.stop() }
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.accent.opacity(0.4)))
    }

    func body(content: Content) -> some View {
        content
            // Pinned above the scrolling content so the actions stay reachable while scrolling.
            .safeAreaInset(edge: .top, spacing: 0) {
                if selection.isSelecting {
                    bar
                        .padding(.horizontal, 40)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(Theme.background)
                        .overlay(alignment: .bottom) { Divider() }
                }
            }
            // Confirmation toast after an action.
            .overlay(alignment: .bottom) {
                if let message = selection.message {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Theme.ink))
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                        .padding(.bottom, 28)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: selection.message)
            .sheet(item: $finishedBook) { FinishedBookSheet(book: $0) }
            .confirmationDialog("Delete \(selection.pendingDelete?.count ?? 0) books?",
                                isPresented: Binding(get: { selection.pendingDelete != nil }, set: { if !$0 { selection.pendingDelete = nil } })) {
                Button("Delete Books", role: .destructive) {
                    let count = selection.pendingDelete?.count ?? 0
                    selection.pendingDelete?.forEach(context.delete)
                    selection.announce("Deleted \(count) books")
                    selection.pendingDelete = nil
                    selection.ids = []
                }
            } message: {
                Text("This can't be undone.")
            }
    }
}

extension View {
    func selectionSupport(_ visibleBooks: [Book]) -> some View {
        modifier(SelectionSupport(visibleBooks: visibleBooks))
    }
}

/// Right-click actions shared by every library layout. While books are selected, right-clicking
/// one of them acts on the whole selection.
struct BookContextMenu: ViewModifier {
    let book: Book
    @Binding var finishedBook: Book?
    @Environment(\.modelContext) private var context
    @Environment(BookSelection.self) private var selection: BookSelection?

    private var targets: [Book] {
        guard let selection, selection.isSelecting, selection.contains(book) else { return [book] }
        return selection.ids.compactMap { context.model(for: $0) as? Book }
    }

    func body(content: Content) -> some View {
        content.contextMenu {
            BookActionMenu(books: targets, onFinished: { finishedBook = $0 }, onDelete: { books in
                if books.count > 1, let selection {
                    selection.pendingDelete = books
                } else {
                    let title = books.first?.title ?? ""
                    books.forEach(context.delete)
                    selection?.announce("Deleted “\(title)”")
                }
            }, onPerformed: { selection?.announce($0) },
               onNewGenre: selection.map { sel in { sel.genreTarget = $0 } })
        }
    }
}

/// Selection circle and accent outline for a book in Select mode. Apply it to the cover (or row)
/// itself so the outline hugs just that, not the text underneath.
struct SelectionMark: ViewModifier {
    let book: Book
    var cornerRadius: CGFloat = 3
    @Environment(BookSelection.self) private var selection: BookSelection?

    func body(content: Content) -> some View {
        if let selection, selection.isSelecting {
            let selected = selection.contains(book)
            content
                .overlay(alignment: .topLeading) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(selected ? Theme.accent : Color.white)
                        .background(Circle().fill(selected ? Color.white : Color.black.opacity(0.25)))
                        .shadow(radius: 2)
                        .padding(6)
                }
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Theme.accent, lineWidth: 3)
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    func selectionMark(_ book: Book, cornerRadius: CGFloat = 3) -> some View {
        modifier(SelectionMark(book: book, cornerRadius: cornerRadius))
    }
}

/// A book that opens its page when clicked, or toggles its selection while in Select mode.
/// Set `marksSelection` to false when the label draws its own `selectionMark` (e.g. on the cover only).
struct BookLink<Label: View>: View {
    let book: Book
    var marksSelection = true
    @ViewBuilder let label: () -> Label
    @Environment(BookSelection.self) private var selection: BookSelection?

    var body: some View {
        if let selection, selection.isSelecting {
            Button { selection.toggle(book) } label: {
                if marksSelection {
                    label().selectionMark(book, cornerRadius: 0)
                } else {
                    label()
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection.contains(book) ? .isSelected : [])
        } else {
            NavigationLink(value: book, label: label)
                .buttonStyle(.plain)
        }
    }
}

/// Switches between the layouts for a list of books.
struct BookLayoutView: View {
    let books: [Book]
    let layout: LibraryLayout

    var body: some View {
        switch layout {
        case .covers: BookGrid(books: books)
        case .compact: BookGrid(books: books, coverWidth: 90)
        case .list: BookListView(books: books)
        case .spines: BookSpinesView(books: books)
        }
    }
}

// MARK: - List

/// One row per book: small cover, title, author, series, status and rating.
struct BookListView: View {
    let books: [Book]
    @State private var finishedBook: Book?

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(books) { book in
                BookLink(book: book) {
                    BookListRow(book: book)
                }
                .modifier(BookContextMenu(book: book, finishedBook: $finishedBook))
                Divider().opacity(0.5)
            }
        }
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .sheet(item: $finishedBook) { FinishedBookSheet(book: $0) }
    }
}

private struct BookListRow: View {
    let book: Book

    private var status: (text: String, color: Color) {
        if book.isReading { return ("Reading", .orange) }
        if book.isRead { return ("Read", .green) }
        if book.isDNF { return ("DNF", .gray) }
        return ("Unread", Theme.secondary)
    }

    var body: some View {
        HStack(spacing: 16) {
            CoverView(book: book, width: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title.isEmpty ? "Untitled" : book.title)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                Text(book.authorsText.isEmpty ? "Unknown author" : book.authorsText)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                if let series = book.seriesLabel {
                    Text(series)
                        .font(.system(size: 12).italic())
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)

            if book.rating > 0 {
                HStack(spacing: 2) {
                    ForEach(1...5, id: \.self) { star in
                        Image(systemName: star <= book.rating ? "star.fill" : "star")
                            .font(.system(size: 10))
                            .foregroundStyle(star <= book.rating ? Color.orange : Theme.secondary.opacity(0.5))
                    }
                }
            }
            Text(book.pageCount.map { "\($0) pp" } ?? "")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.secondary)
                .frame(width: 64, alignment: .trailing)
            Text(book.publishedYear.map { String($0) } ?? "")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.secondary)
                .frame(width: 44, alignment: .trailing)
            Text(status.text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(status.color)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(status.color.opacity(0.14)))
                .frame(width: 80, alignment: .trailing)
            if book.isOnLoan {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accent)
                    .help(book.loanStatus.label)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: - Spines

/// Books as spines on a shelf. Thicker books (more pages) get wider spines.
struct BookSpinesView: View {
    let books: [Book]
    @State private var finishedBook: Book?

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(books) { book in
                BookLink(book: book) {
                    BookSpine(book: book)
                }
                .modifier(BookContextMenu(book: book, finishedBook: $finishedBook))
                .help(book.title)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .sheet(item: $finishedBook) { FinishedBookSheet(book: $0) }
    }
}

private struct BookSpine: View {
    let book: Book
    private let height: CGFloat = 210

    /// Stable hue from the title (unlike `hashValue`, it is the same on every launch).
    private var hue: Double {
        let sum = book.title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }
        return Double(sum) / 360
    }

    private var width: CGFloat {
        let pages = CGFloat(book.pageCount ?? 300)
        return min(max(pages / 14, 30), 58)
    }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [Color(hue: hue, saturation: 0.40, brightness: 0.52),
                         Color(hue: hue, saturation: 0.40, brightness: 0.40)],
                startPoint: .leading, endPoint: .trailing)
            Text(book.title.isEmpty ? "Untitled" : book.title)
                .font(Theme.serif(13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: height - 36, alignment: .leading)
                .rotationEffect(.degrees(90))
                .frame(width: width, height: height - 36)
                .padding(.top, 14)
            // Status dot at the foot of the spine.
            VStack {
                Spacer()
                if let color = statusColor {
                    Circle().fill(color).frame(width: 8, height: 8).padding(.bottom, 8)
                }
            }
        }
        .frame(width: width, height: height)
        .saturation(book.isWishlist ? 0.2 : 1)
        .opacity(book.isWishlist ? 0.45 : 1)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay {
            if book.isWishlist {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(Theme.ink.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [5, 3]))
            } else {
                RoundedRectangle(cornerRadius: 2).strokeBorder(.black.opacity(0.2))
            }
        }
        .shadow(color: .black.opacity(book.isWishlist ? 0 : 0.25), radius: 2, x: 1, y: 2)
        .contentShape(Rectangle())
    }

    private var statusColor: Color? {
        if book.isWishlist { return .purple }
        if book.isReading { return .orange }
        if book.isRead { return .green }
        if book.isDNF { return .gray }
        return nil
    }
}
