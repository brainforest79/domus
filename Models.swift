import Foundation
import SwiftData

/// Whether a book is currently out on loan, and in which direction.
enum LoanStatus: String, Codable, CaseIterable, Identifiable {
    case none
    case lentOut
    case borrowed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: "Not on loan"
        case .lentOut: "Lent to a friend"
        case .borrowed: "Borrowed from a friend"
        }
    }

    var friendPrompt: String {
        self == .borrowed ? "Borrowed from" : "Lent to"
    }
}

@Model
final class Book {
    var title: String = ""
    /// Comma separated author names.
    var authorsText: String = ""
    var isbn: String = ""
    var publisher: String = ""
    var publishedYear: Int?
    var pageCount: Int?
    var language: String = ""
    var summary: String = ""
    var notes: String = ""
    /// Genre tags, shown as chips.
    var genres: [String] = []

    @Attribute(.externalStorage) var coverData: Data?

    /// The book's EPUB file, when one has been attached for reading inside the app.
    @Attribute(.externalStorage) var epubData: Data?
    /// Reading position in the EPUB: chapter index, scroll fraction within it, and overall progress (0...1).
    var epubChapter: Int = 0
    var epubScroll: Double = 0
    var epubProgress: Double = 0

    /// True for a book that is wanted but not owned yet. It shows on the shelf with a distinct look.
    var isWishlist: Bool = false

    var isRead: Bool = false
    /// True while the book is being read right now.
    var isReading: Bool = false
    var dateStarted: Date?
    /// True when the reader gave up on the book ("did not finish").
    var isDNF: Bool = false
    var dateDNF: Date?
    var dateAdded: Date = Date.now
    var dateRead: Date?
    /// The reader's star rating from 1 to 5; 0 means not rated.
    var rating: Int = 0
    /// The reader's own written review.
    var review: String = ""

    var loanStatus: LoanStatus = LoanStatus.none
    var loanFriend: String = ""
    var loanDate: Date?

    /// Shelves this book was picked for by hand.
    var shelves: [Shelf] = []

    var series: Series?
    /// Legacy whole-number position, kept so existing libraries still load. Use `seriesPosition`.
    var seriesNumber: Int?
    /// Position in the series; fractional values (e.g. 0.5) are allowed.
    var seriesNumberValue: Double?

    /// Position in the series, reading old whole-number data when no fractional value is stored.
    var seriesPosition: Double? {
        get { seriesNumberValue ?? seriesNumber.map(Double.init) }
        set {
            seriesNumberValue = newValue
            seriesNumber = nil
        }
    }

    /// Further positions when one book collects several volumes (e.g. parts 1 and 2 in one book).
    /// `seriesPosition` holds the lowest; these are the rest.
    var seriesAdditionalPositions: [Double] = []

    /// Every series position this book covers, ascending.
    var seriesPositions: [Double] {
        get { (seriesPosition.map { [$0] } ?? []) + seriesAdditionalPositions }
        set {
            let sorted = Array(Set(newValue)).sorted()
            seriesPosition = sorted.first
            seriesAdditionalPositions = Array(sorted.dropFirst())
        }
    }

    init(title: String = "") {
        self.title = title
    }

    var authorList: [String] {
        authorsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var isOnLoan: Bool { loanStatus != .none }

    /// "Series title #2" style label, if the book belongs to a series.
    var seriesLabel: String? {
        guard let series else { return nil }
        let positions = seriesPositions
        if !positions.isEmpty {
            let text = positions.map { $0.formatted(.number.grouping(.never)) }.joined(separator: ", ")
            return "\(series.title) #\(text)"
        }
        return series.title
    }

    /// Moves a wishlist book onto the shelf as an owned book.
    func markOwned() {
        isWishlist = false
        dateAdded = Date.now
    }

    func setRead(_ value: Bool) {
        isRead = value
        dateRead = value ? Date.now : nil
        if value {
            isReading = false
            isDNF = false
            dateDNF = nil
        }
    }

    /// Marks the book as abandoned. Clears the reading and read states.
    func setDNF(_ value: Bool) {
        isDNF = value
        dateDNF = value ? Date.now : nil
        if value {
            isReading = false
            isRead = false
            dateRead = nil
        }
    }

    /// Marks the book as being read right now (or stops reading it). Starting clears the "read" state.
    func setReading(_ value: Bool) {
        isReading = value
        if value {
            isRead = false
            dateRead = nil
            isDNF = false
            dateDNF = nil
            dateStarted = Date.now
        }
    }

    func returnLoan() {
        loanStatus = .none
        loanFriend = ""
        loanDate = nil
    }

    /// Case- and diacritic-insensitive match against title, authors, series, genres, publisher,
    /// notes and ISBN. Every word of the query must match somewhere, so "rowling prince" finds
    /// a book whose author and title each contain one of the words.
    func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }
        let fields = [title, authorsText, series?.title ?? "", publisher, notes] + genres
        let digits = BookLookupService.normalize(isbn)
        return words.allSatisfy { word in
            fields.contains { $0.localizedStandardContains(word) }
                || (!digits.isEmpty && digits.contains(BookLookupService.normalize(word)) && word.contains { $0.isNumber })
        }
    }
}

/// A collection whose books are chosen automatically by rules. All rules that are set must match.
@Model
final class SmartCollection {
    var name: String = ""
    /// Matches books by any of these authors. Empty means any author.
    var authors: [String] = []
    /// Genres to match. Empty means any genre.
    var genres: [String] = []
    /// When true a book needs every listed genre, otherwise any one of them.
    var requiresAllGenres: Bool = false
    /// When true only books with no genre match.
    var onlyWithoutGenre: Bool = false
    /// When true only books with no cover image match.
    var onlyWithoutCover: Bool = false
    var yearFrom: Int?
    var yearTo: Int?
    var dateCreated: Date = Date.now

    init(name: String = "") {
        self.name = name
    }

    func includes(_ book: Book) -> Bool {
        if !authors.isEmpty {
            let wanted = Set(authors.map { $0.lowercased() })
            guard book.authorList.contains(where: { wanted.contains($0.lowercased()) }) else { return false }
        }
        if onlyWithoutGenre && !book.genres.isEmpty { return false }
        if onlyWithoutCover && book.coverData != nil { return false }
        if !genres.isEmpty {
            let owned = Set(book.genres.map { $0.lowercased() })
            let wanted = genres.map { $0.lowercased() }
            let ok = requiresAllGenres ? wanted.allSatisfy(owned.contains) : wanted.contains(where: owned.contains)
            guard ok else { return false }
        }
        if yearFrom != nil || yearTo != nil {
            guard let year = book.publishedYear else { return false }
            if let yearFrom, year < yearFrom { return false }
            if let yearTo, year > yearTo { return false }
        }
        return true
    }

    /// Human-readable summary of the rules, e.g. "Tolkien · Fantasy or Adventure · 1990–1999".
    var ruleSummary: String {
        var parts = [String]()
        if !authors.isEmpty { parts.append(authors.joined(separator: ", ")) }
        if onlyWithoutGenre { parts.append("No genre") }
        if onlyWithoutCover { parts.append("No cover") }
        if !genres.isEmpty { parts.append(genres.joined(separator: requiresAllGenres ? " and " : " or ")) }
        switch (yearFrom, yearTo) {
        case let (from?, to?): parts.append(from == to ? "\(from)" : "\(from)–\(to)")
        case let (from?, nil): parts.append("from \(from)")
        case let (nil, to?): parts.append("until \(to)")
        default: break
        }
        return parts.isEmpty ? "All books" : parts.joined(separator: " · ")
    }
}

/// A user-made shelf in the library. It holds every book with any of its genres,
/// plus any titles the user picked by hand.
@Model
final class Shelf {
    var name: String = ""
    /// Books with any of these genres belong to the shelf.
    var genres: [String] = []
    /// Titles picked by hand, regardless of genre.
    @Relationship(deleteRule: .nullify, inverse: \Book.shelves)
    var books: [Book] = []
    var dateCreated: Date = Date.now

    init(name: String = "") {
        self.name = name
    }

    func includes(_ book: Book) -> Bool {
        if books.contains(where: { $0.persistentModelID == book.persistentModelID }) { return true }
        let wanted = Set(genres.map { $0.lowercased() })
        return book.genres.contains { wanted.contains($0.lowercased()) }
    }

    /// e.g. "Fantasy, Adventure · 3 chosen titles".
    var summary: String {
        var parts = [String]()
        if !genres.isEmpty { parts.append(genres.joined(separator: ", ")) }
        if !books.isEmpty { parts.append("\(books.count) chosen \(books.count == 1 ? "title" : "titles")") }
        return parts.isEmpty ? "Empty shelf" : parts.joined(separator: " · ")
    }
}

/// Background information about an author, fetched online. Books link to authors by name.
@Model
final class Author {
    var name: String = ""
    /// One-line description, e.g. "British author (born 1965)".
    var tagline: String = ""
    var bio: String = ""
    @Attribute(.externalStorage) var photoData: Data?
    var sourceName: String = ""
    var sourceURLString: String = ""
    /// When we last tried to look this author up (set even if nothing was found).
    var fetchedAt: Date?

    init(name: String = "") {
        self.name = name
    }

    var hasDetails: Bool { !bio.isEmpty || photoData != nil }
}

@Model
final class Series {
    var title: String = ""

    @Relationship(deleteRule: .nullify, inverse: \Book.series)
    var books: [Book] = []

    init(title: String = "") {
        self.title = title
    }

    /// Books ordered by their number in the series, unnumbered ones last.
    var sortedBooks: [Book] {
        books.sorted {
            switch ($0.seriesPosition, $1.seriesPosition) {
            case let (a?, b?): a < b
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): $0.title < $1.title
            }
        }
    }

    var authorsSummary: String {
        var seen = Set<String>()
        return books.flatMap(\.authorList).filter { seen.insert($0).inserted }.joined(separator: ", ")
    }
}
