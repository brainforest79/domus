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

/// Right-click actions shared by every library layout.
struct BookContextMenu: ViewModifier {
    let book: Book
    @Binding var finishedBook: Book?
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content.contextMenu {
            if book.isWishlist {
                Button("I Own This Now") { book.markOwned() }
            } else {
                Button(book.isReading ? "Stop Reading" : "Start Reading") { book.setReading(!book.isReading) }
                Button(book.isRead ? "Mark as Unread" : "Mark as Read") {
                    book.setRead(!book.isRead)
                    if book.isRead { finishedBook = book }
                }
                Button(book.isDNF ? "Remove DNF" : "Did Not Finish") { book.setDNF(!book.isDNF) }
            }
            Divider()
            Button("Delete", role: .destructive) { context.delete(book) }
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
                NavigationLink(value: book) {
                    BookListRow(book: book)
                }
                .buttonStyle(.plain)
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
                NavigationLink(value: book) {
                    BookSpine(book: book)
                }
                .buttonStyle(.plain)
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
