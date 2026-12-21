import SwiftUI
import SwiftData

// MARK: - CSV parsing

/// A parsed CSV file: a header row plus data rows.
struct CSVTable {
    var headers: [String]
    var rows: [[String]]

    /// Reads CSV data (UTF-8 with or without a BOM, falling back to Latin-1). Returns nil when there is no header row.
    init?(data: Data) {
        guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var parsed = Self.parse(text)
        guard !parsed.isEmpty else { return nil }
        headers = parsed.removeFirst().map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        rows = parsed
    }

    /// RFC 4180 style parser: quoted fields, escaped quotes (`""`) and line breaks inside quotes.
    /// The delimiter (comma, semicolon or tab) is detected from the first line.
    static func parse(_ text: String) -> [[String]] {
        let characters = Array(text)
        let delimiter = detectDelimiter(characters)
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var index = 0

        func endRow() {
            row.append(field)
            field = ""
            // Ignore completely blank lines.
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }

        while index < characters.count {
            let character = characters[index]
            if inQuotes {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(character)
                }
            } else if character == "\"" {
                inQuotes = true
            } else if character == delimiter {
                row.append(field)
                field = ""
            } else if character == "\n" || character == "\r" || character == "\r\n" {
                endRow()
            } else {
                field.append(character)
            }
            index += 1
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    private static func detectDelimiter(_ characters: [Character]) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var inQuotes = false
        for character in characters {
            if character == "\"" { inQuotes.toggle() }
            else if !inQuotes {
                if character == "\n" || character == "\r" || character == "\r\n" { break }
                if counts[character] != nil { counts[character]! += 1 }
            }
        }
        let best = counts.max { $0.value < $1.value }
        return (best?.value ?? 0) > 0 ? best!.key : ","
    }

    /// The first non-empty value in a column, used as a preview.
    func sample(column: Int) -> String? {
        for row in rows where column < row.count {
            let value = row[column].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        return nil
    }
}

// MARK: - Fields

/// A property of a book that can be filled in from a CSV column.
enum ImportField: String, CaseIterable, Identifiable {
    case title, author, status, finishedDate, rating, review, didNotFinish
    case genres, series, seriesNumber, wantToRead, dateAdded

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: "Title"
        case .author: "Author"
        case .status: "Reading status"
        case .finishedDate: "Date finished"
        case .rating: "Rating"
        case .review: "Review"
        case .didNotFinish: "Did not finish"
        case .genres: "Genres"
        case .series: "Series"
        case .seriesNumber: "Number in series"
        case .wantToRead: "Wishlist"
        case .dateAdded: "Date added"
        }
    }

    /// Lowercased header names that identify this field when guessing columns.
    private var hints: [String] {
        switch self {
        case .title: ["title", "name", "book"]
        case .author: ["author", "authors"]
        case .status: ["status", "reading status"]
        case .finishedDate: ["finished date", "date finished", "date read", "read date", "finished at"]
        case .rating: ["rating", "my rating", "stars"]
        case .review: ["review", "my review"]
        case .didNotFinish: ["did not finish", "dnf"]
        case .genres: ["genres", "genre", "categories"]
        case .series: ["series", "series title"]
        case .seriesNumber: ["series number", "series #", "series no", "number in series"]
        case .wantToRead: ["want to read", "wishlist"]
        case .dateAdded: ["added at", "date added", "added"]
        }
    }

    /// Guesses which column holds each field, by header name.
    static func autoMap(_ headers: [String]) -> [ImportField: Int] {
        let names = headers.map { $0.lowercased() }
        var result: [ImportField: Int] = [:]
        for field in allCases {
            if let exact = field.hints.lazy.compactMap({ names.firstIndex(of: $0) }).first {
                result[field] = exact
            } else if let prefix = field.hints.lazy.compactMap({ hint in names.firstIndex { $0.hasPrefix(hint) } }).first {
                result[field] = prefix
            }
        }
        return result
    }
}

// MARK: - Candidates

/// One CSV row, interpreted as a book, along with whether it already exists.
struct ImportCandidate: Identifiable {
    enum Duplicate {
        /// Matches a book already in the library (or on the wishlist).
        case library(title: String, authors: String, onWishlist: Bool)
        /// Matches an earlier row of the same file.
        case file(title: String)
    }

    /// Row index in the file.
    let id: Int
    var title = ""
    var authors = ""
    var isRead = false
    var isReading = false
    var isDNF = false
    var isWishlist = false
    var finishedDate: Date?
    var rating = 0
    var review = ""
    var genres: [String] = []
    var seriesTitle = ""
    var seriesNumber: Double?
    var dateAdded: Date?
    var duplicate: Duplicate?

    var isLibraryDuplicate: Bool {
        if case .library = duplicate { return true }
        return false
    }

    /// Short summary such as "Finished · 11 Oct 2026 · ★5".
    var detail: String {
        var parts: [String] = []
        if isRead { parts.append(finishedDate.map { "Finished \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Finished") }
        else if isDNF { parts.append("Did not finish") }
        else if isReading { parts.append("Reading") }
        else if isWishlist { parts.append("Wishlist") }
        if rating > 0 { parts.append("★\(rating)") }
        if !seriesTitle.isEmpty {
            parts.append(seriesNumber.map { "\(seriesTitle) #\($0.formatted(.number.grouping(.never)))" } ?? seriesTitle)
        }
        if !genres.isEmpty { parts.append(genres.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }
}

enum BookCSVImporter {
    /// Interprets each row with the chosen column mapping and flags duplicates.
    /// Rows without a title are skipped and counted in `skipped`.
    static func candidates(table: CSVTable, columns: [ImportField: Int], existing: [Book]) -> (items: [ImportCandidate], skipped: Int) {
        func value(_ row: [String], _ field: ImportField) -> String {
            guard let column = columns[field], column < row.count else { return "" }
            return row[column].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var items: [ImportCandidate] = []
        var skipped = 0
        for (index, row) in table.rows.enumerated() {
            var item = ImportCandidate(id: index)
            item.title = value(row, .title)
            guard !item.title.isEmpty else { skipped += 1; continue }
            item.authors = value(row, .author)
            item.review = value(row, .review)
            item.genres = value(row, .genres)
                .split(whereSeparator: { $0 == "," || $0 == ";" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            item.seriesTitle = value(row, .series)
            if !item.seriesTitle.isEmpty {
                item.seriesNumber = Double(value(row, .seriesNumber).replacingOccurrences(of: ",", with: "."))
            }
            item.dateAdded = parseDate(value(row, .dateAdded))
            item.finishedDate = parseDate(value(row, .finishedDate))
            if let rating = Double(value(row, .rating).replacingOccurrences(of: ",", with: ".")) {
                item.rating = min(5, max(0, Int(rating.rounded())))
            }

            // Reading state, from the status text and the "did not finish" flag.
            let status = value(row, .status).lowercased()
            if status.contains("want") || status.contains("wishlist") || status.contains("to read") {
                item.isWishlist = true
            } else if status.contains("did not") || status == "dnf" || status.contains("abandon") {
                item.isDNF = true
            } else if status.contains("reading") || status.contains("progress") {
                item.isReading = true
            } else if status.contains("finish") || status == "read" || status.contains("done") || status.contains("complete") {
                item.isRead = true
            }
            if isTrue(value(row, .didNotFinish)) {
                item.isDNF = true
                item.isRead = false
                item.isReading = false
                item.isWishlist = false
            }
            // A finished date with no status column means the book was read.
            if columns[.status] == nil, item.finishedDate != nil, !item.isDNF { item.isRead = true }
            // A book that has been read (or abandoned) isn't a wish any more.
            if isTrue(value(row, .wantToRead)), !item.isRead, !item.isDNF, !item.isReading { item.isWishlist = true }
            if item.isRead || item.isDNF || item.isReading { item.isWishlist = item.isWishlist && false }
            items.append(item)
        }
        markDuplicates(&items, existing: existing)
        return (items, skipped)
    }

    // MARK: Duplicates

    private static func markDuplicates(_ items: inout [ImportCandidate], existing: [Book]) {
        var libraryByTitle: [String: [Book]] = [:]
        for book in existing { libraryByTitle[fold(book.title), default: []].append(book) }
        var seenInFile: [String: [(authors: String, title: String)]] = [:]

        for index in items.indices {
            let key = fold(items[index].title)
            let authors = items[index].authors
            if let match = libraryByTitle[key]?.first(where: { sameAuthors($0.authorsText, authors) }) {
                items[index].duplicate = .library(title: match.title, authors: match.authorsText, onWishlist: match.isWishlist)
            } else if let earlier = seenInFile[key]?.first(where: { sameAuthors($0.authors, authors) }) {
                items[index].duplicate = .file(title: earlier.title)
            }
            seenInFile[key, default: []].append((authors, items[index].title))
        }
    }

    /// Case-, diacritic- and punctuation-insensitive form used to compare titles and names.
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber || $0.isWhitespace }
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Two author lists match when either is empty, or they share an author (full name or surname).
    private static func sameAuthors(_ a: String, _ b: String) -> Bool {
        let first = names(a), second = names(b)
        if first.isEmpty || second.isEmpty { return true }
        if !Set(first).isDisjoint(with: second) { return true }
        let lastWords = Set(first.compactMap { $0.split(separator: " ").last.map(String.init) })
        return second.contains { name in name.split(separator: " ").last.map { lastWords.contains(String($0)) } ?? false }
    }

    private static func names(_ text: String) -> [String] {
        text.replacingOccurrences(of: " & ", with: ",")
            .replacingOccurrences(of: " and ", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .split(separator: ",")
            .map { fold(String($0)) }
            .filter { !$0.isEmpty }
    }

    // MARK: Parsing helpers

    private static func isTrue(_ text: String) -> Bool {
        ["true", "yes", "y", "1"].contains(text.lowercased())
    }

    /// Parses ISO 8601 timestamps (with or without fractional seconds) and plain `yyyy-MM-dd` dates.
    /// Anything else, such as "Before 2026", returns nil.
    static func parseDate(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        // Drop fractional seconds so any number of digits parses.
        let cleaned = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        if let date = try? Date(cleaned, strategy: .iso8601) { return date }
        if let date = try? Date(cleaned, strategy: Date.ISO8601FormatStyle().year().month().day()) { return date }
        return nil
    }

    // MARK: Import

    /// Inserts the chosen candidates as new books, reusing existing series by name.
    @MainActor
    static func insert(_ chosen: [ImportCandidate], into context: ModelContext, existingSeries: [Series]) -> [Book] {
        var seriesByName: [String: Series] = [:]
        for series in existingSeries { seriesByName[fold(series.title)] = seriesByName[fold(series.title)] ?? series }

        var created: [Book] = []
        for item in chosen {
            let book = Book(title: item.title)
            book.authorsText = item.authors
            book.genres = item.genres
            book.rating = item.rating
            book.review = item.review
            book.isWishlist = item.isWishlist
            book.isRead = item.isRead
            book.dateRead = item.isRead ? item.finishedDate : nil
            book.isDNF = item.isDNF
            book.dateDNF = item.isDNF ? item.finishedDate : nil
            book.isReading = item.isReading
            if let added = item.dateAdded { book.dateAdded = added }
            context.insert(book)

            if !item.seriesTitle.isEmpty {
                let key = fold(item.seriesTitle)
                let series: Series
                if let found = seriesByName[key] {
                    series = found
                } else {
                    series = Series(title: item.seriesTitle)
                    context.insert(series)
                    seriesByName[key] = series
                }
                book.series = series
                if let number = item.seriesNumber { book.seriesPositions = [number] }
            }
            created.append(book)
        }
        return created
    }
}

// MARK: - Sheet

/// Three-part import flow: pick columns, review rows (with duplicates flagged), then import.
struct BookCSVImportSheet: View {
    let table: CSVTable
    let fileName: String
    var onImported: (Int) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var books: [Book]
    @Query private var allSeries: [Series]

    private enum Step { case columns, review }
    private enum Filter: Hashable { case all, new, duplicates }

    @State private var step: Step = .columns
    /// The CSV column assigned to each field, and which fields are switched on.
    @State private var columns: [ImportField: Int]
    @State private var enabled: Set<ImportField>
    @State private var candidates: [ImportCandidate] = []
    @State private var skippedRows = 0
    @State private var selected: Set<Int> = []
    @State private var filter: Filter = .all

    init(table: CSVTable, fileName: String, onImported: @escaping (Int) -> Void) {
        self.table = table
        self.fileName = fileName
        self.onImported = onImported
        let guess = ImportField.autoMap(table.headers)
        _columns = State(initialValue: guess)
        _enabled = State(initialValue: Set(guess.keys))
    }

    var body: some View {
        VStack(spacing: 0) {
            switch step {
            case .columns: columnsStep
            case .review: reviewStep
            }
        }
        .frame(width: 760, height: 600)
        .background(Theme.background)
    }

    // MARK: Step 1 – columns

    /// Only fields that are switched on and have a column.
    private var activeColumns: [ImportField: Int] {
        columns.filter { enabled.contains($0.key) }
    }

    private var columnsStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import books from CSV").font(Theme.serif(22, weight: .semibold))
                Text("\(fileName) · \(table.rows.count) rows. Choose which columns to import.")
                    .font(.callout).foregroundStyle(Theme.secondary)
            }
            .padding(20)

            Divider()
            List(ImportField.allCases) { field in
                HStack(spacing: 12) {
                    Toggle(field.label, isOn: enabledBinding(field))
                        .toggleStyle(.checkbox)
                        .disabled(field == .title || columns[field] == nil)
                        .frame(width: 170, alignment: .leading)
                    Picker(field.label, selection: columnBinding(field)) {
                        Text(field == .title ? "Choose column…" : "Don't import").tag(-1)
                        Divider()
                        ForEach(table.headers.indices, id: \.self) { Text(table.headers[$0]).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                    Text(preview(for: field))
                        .font(.callout)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 2)
            }
            .scrollContentBackground(.hidden)

            Divider()
            HStack {
                if columns[.title] == nil || !enabled.contains(.title) {
                    Label("Pick a column for the title.", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange)
                } else if table.rows.isEmpty {
                    Label("This file has no rows.", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Review") { buildReview() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(columns[.title] == nil || !enabled.contains(.title) || table.rows.isEmpty)
            }
            .padding(16)
        }
    }

    private func enabledBinding(_ field: ImportField) -> Binding<Bool> {
        Binding(
            get: { enabled.contains(field) && columns[field] != nil },
            set: { if $0 { enabled.insert(field) } else { enabled.remove(field) } }
        )
    }

    private func columnBinding(_ field: ImportField) -> Binding<Int> {
        Binding(
            get: { columns[field] ?? -1 },
            set: { newValue in
                if newValue < 0 {
                    columns[field] = nil
                    enabled.remove(field)
                } else {
                    columns[field] = newValue
                    enabled.insert(field)
                }
            }
        )
    }

    private func preview(for field: ImportField) -> String {
        guard enabled.contains(field), let column = columns[field] else { return "" }
        return table.sample(column: column) ?? "(empty)"
    }

    private func buildReview() {
        let result = BookCSVImporter.candidates(table: table, columns: activeColumns, existing: books)
        candidates = result.items
        skippedRows = result.skipped
        // Duplicates start unchecked; the user can opt in.
        selected = Set(result.items.filter { $0.duplicate == nil }.map(\.id))
        filter = .all
        step = .review
    }

    // MARK: Step 2 – review

    private var newCandidates: [ImportCandidate] { candidates.filter { $0.duplicate == nil } }
    private var duplicateCandidates: [ImportCandidate] { candidates.filter { $0.duplicate != nil } }

    private var visible: [ImportCandidate] {
        switch filter {
        case .all: candidates
        case .new: newCandidates
        case .duplicates: duplicateCandidates
        }
    }

    private var reviewStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Review before importing").font(Theme.serif(22, weight: .semibold))
                Text(summaryText).font(.callout).foregroundStyle(Theme.secondary)
                HStack {
                    Picker("Show", selection: $filter) {
                        Text("All (\(candidates.count))").tag(Filter.all)
                        Text("New (\(newCandidates.count))").tag(Filter.new)
                        Text("Already added (\(duplicateCandidates.count))").tag(Filter.duplicates)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 440)
                    Spacer()
                    Button("Select All") { selected.formUnion(visible.map(\.id)) }
                    Button("Select None") { selected.subtract(visible.map(\.id)) }
                }
            }
            .padding(20)

            Divider()
            if visible.isEmpty {
                ContentUnavailableView(
                    filter == .duplicates ? "No duplicates" : "Nothing here",
                    systemImage: filter == .duplicates ? "checkmark.circle" : "tray",
                    description: Text(filter == .duplicates ? "None of these books are on your bookshelf yet." : "")
                )
                .frame(maxHeight: .infinity)
            } else {
                List(visible) { candidate in
                    reviewRow(candidate)
                }
                .scrollContentBackground(.hidden)
            }

            Divider()
            HStack {
                Button("Back") { step = .columns }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import \(selected.count) Book\(selected.count == 1 ? "" : "s")") { runImport() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty)
            }
            .padding(16)
        }
    }

    private var summaryText: String {
        var text = "\(newCandidates.count) new"
        let inLibrary = candidates.filter(\.isLibraryDuplicate).count
        let inFile = duplicateCandidates.count - inLibrary
        if inLibrary > 0 { text += ", \(inLibrary) already on your bookshelf" }
        if inFile > 0 { text += ", \(inFile) repeated in the file" }
        if skippedRows > 0 { text += ". \(skippedRows) row\(skippedRows == 1 ? "" : "s") without a title skipped" }
        return text + "."
    }

    private func reviewRow(_ candidate: ImportCandidate) -> some View {
        let binding = Binding(
            get: { selected.contains(candidate.id) },
            set: { if $0 { selected.insert(candidate.id) } else { selected.remove(candidate.id) } }
        )
        return Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(candidate.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if !candidate.authors.isEmpty {
                        Text("— \(candidate.authors)").foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }
                let detail = candidate.detail
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                if let duplicate = candidate.duplicate {
                    duplicateLabel(duplicate)
                }
            }
        }
        .toggleStyle(.checkbox)
        .padding(.vertical, 3)
    }

    private func duplicateLabel(_ duplicate: ImportCandidate.Duplicate) -> some View {
        let text: String
        switch duplicate {
        case let .library(title, authors, onWishlist):
            let place = onWishlist ? "on your wishlist" : "on your bookshelf"
            text = "Duplicate – already \(place): \(title)" + (authors.isEmpty ? "" : " by \(authors)")
        case let .file(title):
            text = "Duplicate – appears earlier in this file: \(title)"
        }
        return Label(text, systemImage: "doc.on.doc")
            .font(.caption)
            .foregroundStyle(.orange)
            .lineLimit(1)
    }

    private func runImport() {
        let chosen = candidates.filter { selected.contains($0.id) }
        let created = BookCSVImporter.insert(chosen, into: context, existingSeries: allSeries)
        onImported(created.count)
        dismiss()
        // Look up author details one book at a time so the import doesn't flood the network.
        Task {
            for book in created { await AuthorStore.ensureAuthors(for: book, in: context) }
        }
    }
}
