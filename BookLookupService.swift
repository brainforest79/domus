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

        var firstError: Error?
        var foundAnything = false

        if openLibraryCanHelp {
            do {
                if let found = try await fetchOpenLibrary(isbn) {
                    result.fill(from: found, needsCover: needsCover)
                    foundAnything = true
                }
            } catch { firstError = error }
        }

        if result.hasGaps(needsCover: needsCover) {
            do {
                if let found = try await fetchGoogle(isbn) {
                    result.fill(from: found, needsCover: needsCover)
                    foundAnything = true
                }
            } catch { firstError = firstError ?? error }
        }

        if foundAnything && result.summary.isEmpty {
            result.summary = await fetchOpenLibraryDescription(isbn)
        }

        if !foundAnything {
            if let firstError { throw firstError }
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

    /// Fetches a URL with a timeout, rejects non-2xx responses (e.g. Google's 429 quota errors,
    /// which would otherwise look like "no results"), and retries once on failure.
    private static func fetchData(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        var lastError: Error = URLError(.badServerResponse)
        for attempt in 0..<2 {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                    throw URLError(.badServerResponse)
                }
                return data
            } catch {
                lastError = error
                if attempt == 0 { try? await Task.sleep(for: .seconds(1)) }
            }
        }
        throw lastError
    }

    private static func year(from date: String) -> Int? {
        date.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.first { $0 > 1000 }
    }
}
