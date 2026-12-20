import SwiftUI
import SwiftData

struct HomeView: View {
    @Query(sort: \Book.dateAdded, order: .reverse) private var books: [Book]
    @Query(sort: \Series.title) private var series: [Series]
    let onScan: () -> Void
    let onAdd: () -> Void
    @Environment(BookArrival.self) private var arrival: BookArrival?

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    private var reading: [Book] { books.filter(\.isReading) }
    /// The book being read right now takes the hero spot; otherwise the oldest unread one.
    private var upNext: Book? { reading.first ?? books.last { !$0.isRead && !$0.isDNF } }
    private var onLoan: [Book] { books.filter(\.isOnLoan) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    hero
                    if !books.isEmpty {
                        stats
                        if !reading.isEmpty { shelf("Currently Reading", books: reading) }
                        shelf("Recently Added", books: Array(books.prefix(12)), tracksArrival: true)
                        if !onLoan.isEmpty { shelf("On Loan", books: onLoan) }
                    }
                }
                .padding(40)
                .id("top")
            }
            // Scroll to the top so the shelf is on screen when a new book flies in.
            .onChange(of: arrival?.isActive ?? false) { _, isActive in
                if isActive { withAnimation { proxy.scrollTo("top", anchor: .top) } }
            }
        }
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 50) {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(greeting),\nhappy reading.")
                    .font(Theme.serif(44))
                Text(books.isEmpty
                     ? "Your shelves are empty. Scan the barcode of a book to start your library."
                     : "You have \(books.count) books in your library. Pick up where you left off, or add a new find.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink.opacity(0.8))
                    .frame(maxWidth: 380, alignment: .leading)
                HStack {
                    Button { onScan() } label: { Label("Scan a Book", systemImage: "barcode.viewfinder") }
                        .buttonStyle(PillButtonStyle())
                    Button { onAdd() } label: { Label("Add Manually", systemImage: "plus") }
                        .buttonStyle(PillButtonStyle(filled: false))
                }
            }
            Spacer(minLength: 0)
            if let book = upNext {
                NavigationLink(value: book) {
                    HStack(spacing: 22) {
                        CoverView(book: book, width: 120)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(book.isReading ? "NOW READING" : "UP NEXT").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                            Text(book.title).font(Theme.serif(22)).lineLimit(3)
                            Text(book.authorsText).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                        .frame(width: 180, alignment: .leading)
                        .foregroundStyle(Theme.ink)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var stats: some View {
        HStack(spacing: 16) {
            stat("Books", books.count)
            stat("Read", books.filter(\.isRead).count)
            stat("Reading", reading.count)
            stat("Unread", books.filter { !$0.isRead && !$0.isReading && !$0.isDNF }.count)
            stat("Series", series.count)
            stat("On loan", onLoan.count)
        }
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(Theme.serif(30))
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .foregroundStyle(Theme.ink)
    }

    private func shelf(_ title: String, books: [Book], tracksArrival: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(Theme.serif(24))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 28) {
                    ForEach(books) { book in
                        let isArriving = tracksArrival && arrival?.isFlying(book) == true
                        NavigationLink(value: book) { BookCard(book: book, width: 130) }
                            .buttonStyle(.plain)
                            // Hidden until the flying cover lands on it; reports where it sits.
                            .opacity(isArriving ? 0 : 1)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("app")) } action: { frame in
                                if tracksArrival, arrival?.isFlying(book) == true { arrival?.target = frame }
                            }
                    }
                }
                .padding(.vertical, 10)
            }
        }
    }
}

struct LoansView: View {
    @Query(sort: \Book.title) private var books: [Book]

    private var lentOut: [Book] { books.filter { $0.loanStatus == .lentOut } }
    private var borrowed: [Book] { books.filter { $0.loanStatus == .borrowed } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Loans").font(Theme.serif(38))
                    Text("Books you've lent out or borrowed").foregroundStyle(Theme.secondary)
                }
                if lentOut.isEmpty && borrowed.isEmpty {
                    ContentUnavailableView("Nothing on loan", systemImage: "arrow.left.arrow.right", description: Text("Open a book and choose Loan… to record who has it."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
                loanSection("Lent to friends", books: lentOut)
                loanSection("Borrowed from friends", books: borrowed)
            }
            .padding(40)
        }
    }

    @ViewBuilder
    private func loanSection(_ title: String, books: [Book]) -> some View {
        if !books.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(Theme.serif(22))
                ForEach(books) { book in
                    HStack(spacing: 16) {
                        NavigationLink(value: book) {
                            HStack(spacing: 16) {
                                CoverView(book: book, width: 44)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(book.title).font(.system(size: 14, weight: .medium))
                                    Text(detail(for: book)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button("Mark Returned") { book.returnLoan() }
                            .buttonStyle(PillButtonStyle(filled: false))
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
                    .foregroundStyle(Theme.ink)
                }
            }
        }
    }

    private func detail(for book: Book) -> String {
        let who = book.loanFriend.isEmpty ? "a friend" : book.loanFriend
        let verb = book.loanStatus == .lentOut ? "Lent to" : "Borrowed from"
        let since = book.loanDate.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return "\(verb) \(who)\(since)"
    }
}
