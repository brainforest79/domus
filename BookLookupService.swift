import Foundation
import AppKit

/// Book details gathered from online sources.
nonisolated struct BookMetadata: Equatable, Sendable {
    var isbn = ""
    var title = ""
    var authors: [String] = []
    var publisher = ""
    var year: Int?
    var pageCount: Int?
    var language = ""
    var summary = ""
    var coverURL: URL?
}

extension BookMetadata {
    /// True if any field (or the cover URL, when wanted) is still empty.
    nonisolated func hasGaps(needsCover: Bool) -> Bool {
        title.isEmpty || authors.isEmpty || publisher.isEmpty || year == nil || pageCount == nil
            || language.isEmpty || summary.isEmpty || (needsCover && coverURL == nil)
    }

    /// Copies values from `other` into fields that are still empty.
    nonisolated mutating func fill(from other: BookMetadata, needsCover: Bool) {
        if title.isEmpty { title = other.title }
        if authors.isEmpty { authors = other.authors }
        if publisher.isEmpty { publisher = other.publisher }
        if year == nil { year = other.year }
        if pageCount == nil { pageCount = other.pageCount }
        if language.isEmpty { language = other.language }
        if summary.isEmpty { summary = other.summary }
        if needsCover && coverURL == nil { coverURL = other.coverURL }
    }
}

/// Looks up an ISBN on Open Library first and fills the gaps from Google Books.
nonisolated enum BookLookupService {
    static func normalize(_ isbn: String) -> String {
        isbn.filter { $0.isNumber || $0 == "X" || $0 == "x" }.uppercased()
    }

    /// The ISBN in its 13-digit form, so a book stored with its ISBN-10 matches a scanned ISBN-13
    /// (and vice versa). Anything that isn't a plain ISBN-10 is returned just normalized.
    static func canonicalISBN(_ raw: String) -> String {
        let digits = normalize(raw)
        guard digits.count == 10 else { return digits }
        let body = "978" + digits.prefix(9)
        let values = body.compactMap(\.wholeNumberValue)
        guard values.count == 12 else { return digits }
        let sum = values.enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 1 : 3) }
        return body + String((10 - sum % 10) % 10)
    }

    static func isValidISBN(_ isbn: String) -> Bool {
        let digits = normalize(isbn)
        return digits.count == 10 || (digits.count == 13 && (digits.hasPrefix("978") || digits.hasPrefix("979")))
    }

    /// Fills in whatever `known` is missing, asking each source only when it could supply something
    /// that is still missing, to keep the number of requests down:
    /// - nothing is requested if `known` is already complete;
    /// - Open Library goes first and Google Books is only asked about the gaps that remain;
    /// - Open Library's description (two extra requests) is the last resort for a missing summary.
    /// `needsCover` says whether a cover URL is wanted (false when the book already has a cover).
    /// The result contains `known`'s values plus anything newly found. Returns nil when no source
    /// knows the book, and throws only if every request that was needed failed.
    static func lookup(isbn rawISBN: String, known: BookMetadata = BookMetadata(), needsCover: Bool = true) async throws -> BookMetadata? {
        let isbn = normalize(rawISBN)
        var result = known
        result.isbn = isbn

        let openLibraryCanHelp = result.title.isEmpty || result.authors.isEmpty || result.publisher.isEmpty
            || result.year == nil || result.pageCount == nil || (needsCover && result.coverURL == nil)
        if !openLibraryCanHelp && !result.language.isEmpty && !result.summary.isEmpty {
            return result // Already complete: no requests at all.
        }

        var openLibraryError: Error?
        var googleError: Error?
        var foundAnything = false

        if openLibraryCanHelp {
            do {
                if let found = try await fetchOpenLibrary(isbn) {
                    result.fill(from: found, needsCover: needsCover)
                    foundAnything = true
                }
            } catch { openLibraryError = error }
        }

        if result.hasGaps(needsCover: needsCover) {
            do {
                if let found = try await fetchGoogle(isbn) {
                    result.fill(from: found, needsCover: needsCover)
                    foundAnything = true
                }
            } catch {
                googleError = error
                // The Google Books API has a shared daily quota that is often used up (HTTP 429).
                // Google's older Atom feed serves the same catalogue without that quota.
                do {
                    if let found = try await fetchGoogleFeed(isbn) {
                        result.fill(from: found, needsCover: needsCover)
                        foundAnything = true
                    }
                    googleError = nil // The feed answered, so the API failure doesn't matter.
                } catch {}
            }
        }

        if foundAnything && result.summary.isEmpty {
            result.summary = await fetchOpenLibraryDescription(isbn)
        }

        if !foundAnything {
            if let failure = openLibraryError ?? googleError { throw failure }
            return nil
        }
        return result
    }

    /// Covers at least this tall (in pixels) are considered good enough to stop searching.
    private static let goodEnoughHeight: CGFloat = 900

    /// Downloads the best cover for this exact edition. Sources are tried best-quality-first and the
    /// search stops at the first high-resolution image; otherwise the largest image found is used.
    /// Another edition's cover (from the same work) is only used if the edition itself has none,
    /// because it can look quite different (box sets, special editions, other artwork).
    static func cover(for metadata: BookMetadata) async -> Data? {
        let isbn = normalize(metadata.isbn)

        var exactEdition: [() async -> URL?] = []
        if let url = metadata.coverURL { exactEdition.append { url } }
        if !isbn.isEmpty {
            exactEdition.append { URL(string: "https://covers.openlibrary.org/b/isbn/\(isbn)-L.jpg?default=false") }
            // Google's public ISBN cover endpoint (not subject to the API quota). Only zoom=1 returns a
            // real cover here; larger sizes and `fife` return an "image not available" placeholder when
            // requested by ISBN, so don't "improve" this URL.
            exactEdition.append { URL(string: "https://books.google.com/books/content?vid=ISBN\(isbn)&printsec=frontcover&img=1&zoom=1") }
        }
        if let data = await bestImage(from: exactEdition) { return ImageTools.normalized(data) }

        guard !isbn.isEmpty else { return nil }
        let sameWork: [() async -> URL?] = [{
            guard let id = await searchCoverID(isbn) else { return nil }
            return URL(string: "https://covers.openlibrary.org/b/id/\(id)-L.jpg?default=false")
        }]
        return await bestImage(from: sameWork).flatMap { ImageTools.normalized($0) }
    }

    /// One downloadable cover, for letting the user choose between several.
    struct CoverCandidate: Identifiable, Sendable {
        let id = UUID()
        let data: Data
        let width: Int
        let height: Int
        let source: String
        /// False for covers of other editions of the same work.
        let isExactEdition: Bool
    }

    /// Downloads every cover it can find (this edition first, then other editions of the same work)
    /// so the user can pick one. Costs more requests than `cover(for:)`, so only use it on request.
    static func coverCandidates(for metadata: BookMetadata) async -> [CoverCandidate] {
        let isbn = normalize(metadata.isbn)
        var sources: [(label: String, exact: Bool, url: URL)] = []
        if let url = metadata.coverURL { sources.append(("Lookup result", true, url)) }
        if !isbn.isEmpty {
            if let url = URL(string: "https://covers.openlibrary.org/b/isbn/\(isbn)-L.jpg?default=false") {
                sources.append(("Open Library", true, url))
            }
            // Only zoom=1 returns a real cover when asking Google by ISBN (see `cover(for:)`).
            if let url = URL(string: "https://books.google.com/books/content?vid=ISBN\(isbn)&printsec=frontcover&img=1&zoom=1") {
                sources.append(("Google Books", true, url))
            }
            for id in await workCoverIDs(isbn, limit: 5) {
                if let url = URL(string: "https://covers.openlibrary.org/b/id/\(id)-L.jpg?default=false") {
                    sources.append(("Open Library", false, url))
                }
            }
        }

        // Download in parallel, keeping the order above.
        let downloaded: [CoverCandidate?] = await withTaskGroup(of: (Int, CoverCandidate?).self) { group in
            for (index, source) in sources.enumerated() {
                group.addTask {
                    guard let (data, response) = try? await URLSession.shared.data(from: source.url),
                          (response as? HTTPURLResponse)?.statusCode == 200,
                          let size = ImageTools.pixelSize(data),
                          size.width > 60, size.height > 60 else { return (index, nil) }
                    return (index, CoverCandidate(data: data, width: Int(size.width), height: Int(size.height),
                                                  source: source.label, isExactEdition: source.exact))
                }
            }
            var results = [CoverCandidate?](repeating: nil, count: sources.count)
            for await (index, candidate) in group { results[index] = candidate }
            return results
        }

        // Drop duplicates (the same image from two sources).
        var seen = Set<Data>()
        return downloaded.compactMap { $0 }.filter { seen.insert($0.data).inserted }
    }

    /// Downloads candidates in order, stopping at the first high-resolution one; returns the tallest image seen.
    private static func bestImage(from sources: [() async -> URL?]) async -> Data? {
        var best: (data: Data, height: CGFloat)?
        for source in sources {
            guard let url = await source(),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = ImageTools.pixelSize(data),
                  size.width > 60, size.height > 60 else { continue }
            if size.height > (best?.height ?? 0) { best = (data, size.height) }
            if size.height >= goodEnoughHeight { break }
        }
        return best?.data
    }

    /// Rewrites a Google Books thumbnail link to request a large rendition instead of the tiny default.
    private static func largeGoogleCover(_ link: String) -> URL? {
        guard var components = URLComponents(string: link.replacingOccurrences(of: "http://", with: "https://")) else { return nil }
        var items = (components.queryItems ?? []).filter { $0.name != "zoom" && $0.name != "edge" && $0.name != "fife" }
        items.append(URLQueryItem(name: "fife", value: "w1600"))
        components.queryItems = items
        return components.url
    }

    // MARK: - Open Library

    private struct OLSearch: Decodable {
        struct Doc: Decodable { var cover_i: Int?; var key: String? }
        var docs: [Doc]?
    }

    private static func searchWork(_ isbn: String) async -> OLSearch.Doc? {
        guard let url = URL(string: "https://openlibrary.org/search.json?q=isbn:\(isbn)&fields=cover_i,key&limit=1"),
              let data = try? await fetchData(url),
              let result = try? JSONDecoder().decode(OLSearch.self, from: data) else { return nil }
        return result.docs?.first
    }

    /// Cover ID of the work an ISBN belongs to, used when the exact edition has no cover.
    private static func searchCoverID(_ isbn: String) async -> Int? {
        await searchWork(isbn)?.cover_i
    }

    private struct OLWorkCovers: Decodable { var covers: [Int]? }

    /// Up to `limit` cover IDs from the various editions of the work an ISBN belongs to.
    private static func workCoverIDs(_ isbn: String, limit: Int) async -> [Int] {
        guard let work = await searchWork(isbn) else { return [] }
        var ids = [Int]()
        if let first = work.cover_i { ids.append(first) }
        if let key = work.key, let url = URL(string: "https://openlibrary.org\(key).json"),
           let data = try? await fetchData(url),
           let more = (try? JSONDecoder().decode(OLWorkCovers.self, from: data))?.covers {
            ids += more.filter { $0 > 0 && !ids.contains($0) }
        }
        return Array(ids.prefix(limit))
    }

    private struct OLBook: Decodable {
        struct Named: Decodable { var name: String }
        struct Cover: Decodable { var large: String?; var medium: String? }
        var title: String?
        var subtitle: String?
        var authors: [Named]?
        var publishers: [Named]?
        var publish_date: String?
        var number_of_pages: Int?
        var cover: Cover?
    }

    private static func fetchOpenLibrary(_ isbn: String) async throws -> BookMetadata? {
        guard let url = URL(string: "https://openlibrary.org/api/books?bibkeys=ISBN:\(isbn)&format=json&jscmd=data") else { return nil }
        let data = try await fetchData(url)
        let decoded = try JSONDecoder().decode([String: OLBook].self, from: data)
        guard let book = decoded["ISBN:\(isbn)"], let title = book.title else { return nil }

        var metadata = BookMetadata(isbn: isbn)
        metadata.title = [title, book.subtitle].compactMap { $0 }.joined(separator: ": ")
        metadata.authors = book.authors?.map(\.name) ?? []
        metadata.publisher = book.publishers?.first?.name ?? ""
        metadata.year = book.publish_date.flatMap(year(from:))
        metadata.pageCount = book.number_of_pages
        metadata.coverURL = (book.cover?.large ?? book.cover?.medium).flatMap(URL.init(string:))
        return metadata
    }

    private struct OLEdition: Decodable {
        struct WorkRef: Decodable { var key: String }
        var works: [WorkRef]?
    }

    /// Open Library's description lives on the work record. It is either a plain string or `{ "value": ... }`.
    private struct OLWork: Decodable {
        var description: String?
        enum CodingKeys: String, CodingKey { case description }
        enum ValueKeys: String, CodingKey { case value }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try? container.decode(String.self, forKey: .description) {
                description = text
            } else if let nested = try? container.nestedContainer(keyedBy: ValueKeys.self, forKey: .description) {
                description = try? nested.decode(String.self, forKey: .value)
            }
        }
    }

    /// Best-effort: returns an empty string if the book has no description or a request fails.
    private static func fetchOpenLibraryDescription(_ isbn: String) async -> String {
        guard let editionURL = URL(string: "https://openlibrary.org/isbn/\(isbn).json"),
              let editionData = try? await fetchData(editionURL),
              let workKey = (try? JSONDecoder().decode(OLEdition.self, from: editionData))?.works?.first?.key,
              let workURL = URL(string: "https://openlibrary.org\(workKey).json"),
              let workData = try? await fetchData(workURL),
              let text = (try? JSONDecoder().decode(OLWork.self, from: workData))?.description else { return "" }
        return text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Google Books

    private struct GBResponse: Decodable {
        struct Item: Decodable { var volumeInfo: Info }
        struct Info: Decodable {
            struct Links: Decodable { var thumbnail: String?; var smallThumbnail: String? }
            var title: String?
            var subtitle: String?
            var authors: [String]?
            var publisher: String?
            var publishedDate: String?
            var description: String?
            var pageCount: Int?
            var language: String?
            var imageLinks: Links?
            struct Identifier: Decodable { var identifier: String }
            var industryIdentifiers: [Identifier]?
        }
        var items: [Item]?
    }

    private static func fetchGoogle(_ isbn: String) async throws -> BookMetadata? {
        guard let url = URL(string: "https://www.googleapis.com/books/v1/volumes?q=isbn:\(isbn)&maxResults=1") else { return nil }
        let data = try await fetchData(url)
        let decoded = try JSONDecoder().decode(GBResponse.self, from: data)
        guard let info = decoded.items?.first?.volumeInfo, let title = info.title else { return nil }

        var metadata = BookMetadata(isbn: isbn)
        metadata.title = [title, info.subtitle].compactMap { $0 }.joined(separator: ": ")
        metadata.authors = info.authors ?? []
        metadata.publisher = info.publisher ?? ""
        metadata.year = info.publishedDate.flatMap(year(from:))
        metadata.pageCount = info.pageCount
        metadata.summary = info.description ?? ""
        if let code = info.language {
            metadata.language = Locale.current.localizedString(forLanguageCode: code)?.capitalized ?? code
        }
        if let link = info.imageLinks?.thumbnail ?? info.imageLinks?.smallThumbnail {
            metadata.coverURL = largeGoogleCover(link)
        }
        return metadata
    }

    // MARK: - Google Books feed (no API quota)

    /// Google's legacy Atom feed. It isn't covered by the API's daily quota, so it still works
    /// when `fetchGoogle` gets a 429. Only the first result is read.
    private static func fetchGoogleFeed(_ isbn: String) async throws -> BookMetadata? {
        guard let url = URL(string: "https://www.google.com/books/feeds/volumes?q=isbn:\(isbn)&max-results=1") else { return nil }
        let data = try await fetchData(url)
        let parser = AtomFeedParser(isbn: isbn)
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        guard !parser.metadata.title.isEmpty else { return nil }
        return parser.metadata
    }

    /// Reads the first `<entry>` of a Google Books Atom feed into `BookMetadata`.
    private final class AtomFeedParser: NSObject, XMLParserDelegate {
        private(set) var metadata: BookMetadata
        private var inEntry = false
        private var finished = false
        private var text = ""
        private var titles: [String] = []

        init(isbn: String) { metadata = BookMetadata(isbn: isbn) }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            guard !finished else { return }
            if elementName == "entry" { inEntry = true }
            guard inEntry else { return }
            if elementName == "link", attributes["rel"]?.hasSuffix("/thumbnail") == true, let href = attributes["href"] {
                metadata.coverURL = largeGoogleCover(href)
            }
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inEntry { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            guard inEntry, !finished else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch elementName {
            case "dc:title": if !value.isEmpty { titles.append(value) }
            case "dc:creator": if !value.isEmpty { metadata.authors.append(value) }
            case "dc:publisher": if metadata.publisher.isEmpty { metadata.publisher = value }
            case "dc:date": if metadata.year == nil { metadata.year = year(from: value) }
            case "dc:format":
                // Formats look like "352 pages"; "0 pages" means unknown.
                if value.hasSuffix(" pages"), let pages = Int(value.dropLast(6)), pages > 0 { metadata.pageCount = pages }
            case "dc:language":
                if !value.isEmpty { metadata.language = Locale.current.localizedString(forLanguageCode: value)?.capitalized ?? value }
            case "dc:description": metadata.summary = Self.unescape(value)
            case "entry":
                metadata.title = titles.joined(separator: ": ")
                finished = true
            default: break
            }
        }

        /// The feed double-encodes HTML entities (e.g. `&#39;`), so they survive XML decoding.
        private static func unescape(_ value: String) -> String {
            var result = value
            let named: [String: String] = ["&quot;": "\"", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
            for (entity, character) in named {
                result = result.replacingOccurrences(of: entity, with: character)
            }
            result = result.replacingOccurrences(of: "&amp;", with: "&") // Last, so "&amp;lt;" isn't unescaped twice.
            // Numeric entities such as &#39; or &#x27;.
            while let range = result.range(of: #"&#(x[0-9A-Fa-f]+|[0-9]+);"#, options: .regularExpression) {
                let body = result[range].dropFirst(2).dropLast()
                let code = body.hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
                let replacement = code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
                result.replaceSubrange(range, with: replacement)
            }
            return result
        }
    }

    // MARK: - Search by title / author

    /// One candidate from a title/author search. `isbn` is empty when the source doesn't know one.
    struct SearchResult: Identifiable, Sendable {
        let id = UUID()
        var title: String
        var authors: [String]
        var year: Int?
        var publisher = ""
        var pageCount: Int?
        var isbn = ""
        var coverURL: URL?

        /// The list shows Open Library's medium thumbnail; saving wants the large one.
        var largeCoverURL: URL? {
            guard let coverURL else { return nil }
            return URL(string: coverURL.absoluteString.replacingOccurrences(of: "-M.jpg", with: "-L.jpg"))
        }

        var metadata: BookMetadata {
            var metadata = BookMetadata(isbn: isbn)
            metadata.title = title
            metadata.authors = authors
            metadata.publisher = publisher
            metadata.year = year
            metadata.pageCount = pageCount
            metadata.coverURL = coverURL
            return metadata
        }
    }

    /// Searches for books without needing an ISBN. Open Library goes first (no quota); Google Books
    /// is only asked when that gives few results. Throws only if every request that was needed failed.
    static func search(title: String, author: String = "") async throws -> [SearchResult] {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = author.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty || !author.isEmpty else { return [] }

        var results: [SearchResult] = []
        var openLibraryError: Error?
        var googleError: Error?

        do { results = try await searchOpenLibrary(title: title, author: author) } catch { openLibraryError = error }

        if results.count < 5 {
            do {
                let extra = try await searchGoogle(title: title, author: author)
                // Skip books that Open Library already returned.
                let known = Set(results.map { duplicateKey($0) })
                results += extra.filter { !known.contains(duplicateKey($0)) }
            } catch { googleError = error }
        }

        if results.isEmpty, let failure = openLibraryError ?? googleError { throw failure }
        return results
    }

    private static func duplicateKey(_ result: SearchResult) -> String {
        let author = result.authors.first ?? ""
        return (result.title + "|" + author).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Prefers an ISBN-13, falling back to an ISBN-10.
    private static func bestISBN(_ candidates: [String]) -> String {
        let cleaned = candidates.map(normalize)
        return cleaned.first { $0.count == 13 && isValidISBN($0) }
            ?? cleaned.first { $0.count == 10 }
            ?? ""
    }

    private struct OLSearchResults: Decodable {
        struct Doc: Decodable {
            var title: String?
            var author_name: [String]?
            var first_publish_year: Int?
            var publisher: [String]?
            var isbn: [String]?
            var cover_i: Int?
            var number_of_pages_median: Int?
        }
        var docs: [Doc]?
    }

    private static func searchOpenLibrary(title: String, author: String) async throws -> [SearchResult] {
        guard var components = URLComponents(string: "https://openlibrary.org/search.json") else { return [] }
        var items = [URLQueryItem]()
        if !title.isEmpty { items.append(URLQueryItem(name: "title", value: title)) }
        if !author.isEmpty { items.append(URLQueryItem(name: "author", value: author)) }
        items.append(URLQueryItem(name: "fields", value: "title,author_name,first_publish_year,publisher,isbn,cover_i,number_of_pages_median"))
        items.append(URLQueryItem(name: "limit", value: "25"))
        components.queryItems = items
        guard let url = components.url else { return [] }

        let data = try await fetchData(url)
        let decoded = try JSONDecoder().decode(OLSearchResults.self, from: data)
        return (decoded.docs ?? []).compactMap { doc in
            guard let title = doc.title, !title.isEmpty else { return nil }
            return SearchResult(
                title: title,
                authors: doc.author_name ?? [],
                year: doc.first_publish_year,
                publisher: doc.publisher?.first ?? "",
                pageCount: doc.number_of_pages_median,
                isbn: bestISBN(doc.isbn ?? []),
                coverURL: doc.cover_i.flatMap { URL(string: "https://covers.openlibrary.org/b/id/\($0)-M.jpg") })
        }
    }

    private static func searchGoogle(title: String, author: String) async throws -> [SearchResult] {
        guard var components = URLComponents(string: "https://www.googleapis.com/books/v1/volumes") else { return [] }
        var terms = [String]()
        if !title.isEmpty { terms.append("intitle:\(title)") }
        if !author.isEmpty { terms.append("inauthor:\(author)") }
        components.queryItems = [URLQueryItem(name: "q", value: terms.joined(separator: " ")),
                                 URLQueryItem(name: "maxResults", value: "20"),
                                 URLQueryItem(name: "printType", value: "books")]
        guard let url = components.url else { return [] }

        let data = try await fetchData(url)
        let decoded = try JSONDecoder().decode(GBResponse.self, from: data)
        return (decoded.items ?? []).compactMap { item in
            let info = item.volumeInfo
            guard let title = info.title, !title.isEmpty else { return nil }
            return SearchResult(
                title: [title, info.subtitle].compactMap { $0 }.joined(separator: ": "),
                authors: info.authors ?? [],
                year: info.publishedDate.flatMap(year(from:)),
                publisher: info.publisher ?? "",
                pageCount: info.pageCount,
                isbn: bestISBN((info.industryIdentifiers ?? []).map(\.identifier)),
                coverURL: (info.imageLinks?.thumbnail ?? info.imageLinks?.smallThumbnail)
                    .flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) })
        }
    }

    // MARK: - Networking

    /// Why a lookup service refused a request, in words the user can act on.
    enum LookupError: LocalizedError {
        case http(status: Int, source: String)

        var errorDescription: String? {
            switch self {
            case .http(429, let source):
                "\(source) has temporarily limited lookups (too many requests). Try again later, or fill in the details by hand."
            case .http(let status, let source):
                "\(source) isn't responding properly (error \(status)). Try again later, or fill in the details by hand."
            }
        }
    }

    private static func sourceName(for url: URL) -> String {
        let host = url.host() ?? "The lookup service"
        if host.contains("openlibrary") { return "Open Library" }
        if host.contains("google") { return "Google Books" }
        return host
    }

    /// Fetches a URL with a timeout, rejects non-2xx responses (e.g. Google's 429 quota errors,
    /// which would otherwise look like "no results"), and retries once on transient failure.
    private static func fetchData(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        var lastError: Error = URLError(.badServerResponse)
        for attempt in 0..<2 {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                    throw LookupError.http(status: status, source: sourceName(for: url))
                }
                return data
            } catch {
                lastError = error
                // Client errors, including 429 quota limits, won't improve on a retry.
                if case LookupError.http(let status, _) = error, (400..<500).contains(status) { break }
                if attempt == 0 { try? await Task.sleep(for: .seconds(1)) }
            }
        }
        throw lastError
    }

    private static func year(from date: String) -> Int? {
        date.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.first { $0 > 1000 }
    }
}
