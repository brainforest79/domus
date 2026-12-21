import Foundation
import SwiftData

/// Goldmine-style condition grades, best first. Stored as the short code (e.g. "NM").
enum VinylGrade {
    static let all: [(code: String, name: String)] = [
        ("M", "Mint"),
        ("NM", "Near Mint"),
        ("VG+", "Very Good Plus"),
        ("VG", "Very Good"),
        ("G+", "Good Plus"),
        ("G", "Good"),
        ("F", "Fair"),
        ("P", "Poor")
    ]

    static let codes: [String] = all.map(\.code)

    static func name(for code: String) -> String {
        all.first { $0.code == code }?.name ?? code
    }
}

/// One track on a record. Stored inside the record, so there is nothing extra to manage.
nonisolated struct VinylTrack: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    /// Side and number as printed on the record, e.g. "A1" or "B2".
    var position = ""
    var title = ""
    var durationSeconds: Int?

    /// "3:45", or "" when the length is unknown.
    var durationText: String {
        guard let durationSeconds else { return "" }
        return "\(durationSeconds / 60):" + String(format: "%02d", durationSeconds % 60)
    }

    /// Reads "3:45" (or plain seconds); nil if it isn't a valid length.
    static func seconds(from text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        switch parts.count {
        case 1: return parts[0]
        case 2: if let minutes = parts[0], let seconds = parts[1], seconds < 60 { return minutes * 60 + seconds } else { return nil }
        default: return nil
        }
    }

    /// The side letter ("A", "B"...) taken from the position, or "" when there isn't one.
    var side: String {
        guard let first = position.first, first.isLetter else { return "" }
        return String(first).uppercased()
    }
}

/// A vinyl record in the collection (or on the wishlist).
@Model
final class VinylRecord {
    var title: String = ""
    var artist: String = ""
    var label: String = ""
    var year: Int?
    var genres: [String] = []

    /// Record diameter in inches: 7, 10 or 12.
    var sizeInches: Int?
    /// Playback speed: 33, 45 or 78 RPM.
    var speedRPM: Int?
    var discCount: Int = 1
    /// Vinyl colour or pressing details, e.g. "Clear, 180g, first pressing".
    var pressing: String = ""
    var catalogNumber: String = ""
    /// UPC/EAN barcode, typed in by hand or filled in by the editor's Look Up (MusicBrainz / Discogs).
    var barcode: String = ""

    /// Goldmine grade codes ("M", "NM", "VG+"...); empty means not graded.
    var mediaGrade: String = ""
    var sleeveGrade: String = ""
    var pricePaid: Double?
    var dateAcquired: Date?

    var notes: String = ""
    @Attribute(.externalStorage) var coverData: Data?
    /// Tracklist in playing order.
    var tracks: [VinylTrack] = []
    /// Discogs release number (the digits of a code like [r23966828]); nil if unknown.
    var discogsID: Int?

    /// True for a record that is wanted but not owned yet.
    var isWishlist: Bool = false
    var dateAdded: Date = Date.now

    var loanStatus: LoanStatus = LoanStatus.none
    var loanFriend: String = ""
    var loanDate: Date?

    init(title: String = "") {
        self.title = title
    }

    var isOnLoan: Bool { loanStatus != .none }

    func returnLoan() {
        loanStatus = .none
        loanFriend = ""
        loanDate = nil
    }

    /// Moves a wishlist record into the collection.
    func markOwned() {
        isWishlist = false
        dateAdded = Date.now
    }

    /// "12\" · 33 RPM · 2 discs", for the parts that are set.
    var formatSummary: String {
        var parts = [String]()
        if let sizeInches { parts.append("\(sizeInches)\"") }
        if let speedRPM { parts.append("\(speedRPM) RPM") }
        if discCount > 1 { parts.append("\(discCount) discs") }
        return parts.joined(separator: " · ")
    }

    /// Case- and diacritic-insensitive match; every word of the query must match somewhere.
    func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }
        let fields = [title, artist, label, pressing, catalogNumber, barcode, notes, year.map(String.init) ?? ""] + genres
        return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
    }
}

/// A vinyl collection whose records are chosen automatically by rules. All rules that are set must match.
@Model
final class VinylSmartCollection {
    var name: String = ""
    /// Matches records by any of these artists. Empty means any artist.
    var artists: [String] = []
    var genres: [String] = []
    /// When true a record needs every listed genre, otherwise any one of them.
    var requiresAllGenres: Bool = false
    var yearFrom: Int?
    var yearTo: Int?
    /// Matches records whose media grade is any of these codes. Empty means any condition.
    var mediaGrades: [String] = []
    var dateCreated: Date = Date.now

    init(name: String = "") {
        self.name = name
    }

    func includes(_ record: VinylRecord) -> Bool {
        if record.isWishlist { return false }
        if !artists.isEmpty {
            let wanted = Set(artists.map { $0.lowercased() })
            guard wanted.contains(record.artist.lowercased()) else { return false }
        }
        if !genres.isEmpty {
            let owned = Set(record.genres.map { $0.lowercased() })
            let wanted = genres.map { $0.lowercased() }
            let ok = requiresAllGenres ? wanted.allSatisfy(owned.contains) : wanted.contains(where: owned.contains)
            guard ok else { return false }
        }
        if yearFrom != nil || yearTo != nil {
            guard let year = record.year else { return false }
            if let yearFrom, year < yearFrom { return false }
            if let yearTo, year > yearTo { return false }
        }
        if !mediaGrades.isEmpty, !mediaGrades.contains(record.mediaGrade) { return false }
        return true
    }

    /// Human-readable summary of the rules, e.g. "Miles Davis · Jazz · 1960–1969".
    var ruleSummary: String {
        var parts = [String]()
        if !artists.isEmpty { parts.append(artists.joined(separator: ", ")) }
        if !genres.isEmpty { parts.append(genres.joined(separator: requiresAllGenres ? " and " : " or ")) }
        switch (yearFrom, yearTo) {
        case let (from?, to?): parts.append(from == to ? "\(from)" : "\(from)–\(to)")
        case let (from?, nil): parts.append("from \(from)")
        case let (nil, to?): parts.append("until \(to)")
        default: break
        }
        if !mediaGrades.isEmpty { parts.append("Condition " + mediaGrades.joined(separator: "/")) }
        return parts.isEmpty ? "All records" : parts.joined(separator: " · ")
    }
}
