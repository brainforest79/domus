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

    var isRead: Bool = false
    /// True while the book is being read right now.
    var isReading: Bool = false
    var dateStarted: Date?
    /// True when the reader gave up on the book ("did not finish").
    var isDNF: Bool = false
    var dateDNF: Date?
    var dateAdded: Date = Date.now
    var dateRead: Date?

    var loanStatus: LoanStatus = LoanStatus.none
    var loanFriend: String = ""
    var loanDate: Date?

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

    init(title: String = "") {
        self.title = title
    }

    var authorList: [String] {
        authorsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var isOnLoan: Bool { loanStatus != .none }

    /// "Series title #2" style label, if the book belongs to a series.
    var seriesLabel: String? {
        guard let series else { return nil }
        if let seriesPosition { return "\(series.title) #\(seriesPosition.formatted(.number.grouping(.never)))" }
        return series.title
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
