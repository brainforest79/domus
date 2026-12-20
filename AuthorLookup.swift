import Foundation
import SwiftData

/// Author details gathered from online sources.
nonisolated struct AuthorInfo: Sendable {
    var name: String
    var tagline = ""
    var bio = ""
    var photoURL: URL?
    var sourceName = ""
    var sourceURL: URL?
}

/// Finds a short bio and photo for an author, trying Wikipedia first and Open Library second.
/// Neither needs an API key.
nonisolated enum AuthorLookupService {
    /// Words that, when present in a Wikipedia description, suggest the page is about a writer
    /// rather than someone else with the same name.
    private static let writerWords = ["author", "writer", "novelist", "poet", "playwright", "journalist",
                                      "essayist", "screenwriter", "illustrator", "cartoonist", "historian",
                                      "philosopher", "biographer", "critic", "mangaka", "lyricist", "scholar"]

    static func lookup(name rawName: String, bookTitle: String = "") async -> AuthorInfo? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let info = await wikipedia(name) { return info }
        return await openLibrary(name)
    }

    /// Downloads and normalizes a photo.
    static func photo(from url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(for: request(url)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return ImageTools.normalized(data, maxDimension: 800)
    }

    // MARK: - Wikipedia

    private static func wikipedia(_ name: String) async -> AuthorInfo? {
        // The summary endpoint follows redirects, so an exact name usually resolves straight away.
        if let info = await wikipediaSummary(title: name, requiring: name) { return info }

        // Otherwise search, and accept the first hit that looks like a writer with a matching surname.
        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        components.queryItems = [
            .init(name: "action", value: "query"), .init(name: "list", value: "search"),
            .init(name: "srsearch", value: "\(name) author"), .init(name: "srlimit", value: "3"),
            .init(name: "format", value: "json")
        ]
        guard let url = components.url,
              let json = await getJSON(url),
              let hits = (json["query"] as? [String: Any])?["search"] as? [[String: Any]] else { return nil }
        for hit in hits {
            if let title = hit["title"] as? String,
               let info = await wikipediaSummary(title: title, requiring: name) { return info }
        }
        return nil
    }

    private static func wikipediaSummary(title: String, requiring name: String) async -> AuthorInfo? {
        var components = URLComponents(string: "https://en.wikipedia.org/api/rest_v1/page/summary/")!
        components.percentEncodedPath += title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        guard let url = components.url, let json = await getJSON(url),
              (json["type"] as? String) == "standard",
              let pageTitle = json["title"] as? String,
              let extract = json["extract"] as? String, !extract.isEmpty else { return nil }

        let description = (json["description"] as? String) ?? ""
        let looksLikeWriter = writerWords.contains { description.localizedCaseInsensitiveContains($0) }
        guard looksLikeWriter, sharesSurname(pageTitle, name) else { return nil }

        var info = AuthorInfo(name: name)
        info.tagline = description
        info.bio = extract
        info.sourceName = "Wikipedia"
        if let thumb = (json["thumbnail"] as? [String: Any])?["source"] as? String { info.photoURL = URL(string: thumb) }
        if let page = ((json["content_urls"] as? [String: Any])?["desktop"] as? [String: Any])?["page"] as? String {
            info.sourceURL = URL(string: page)
        }
        return info
    }

    /// Guards against wrong matches: the last word of the author's name must appear in the page title.
    private static func sharesSurname(_ title: String, _ name: String) -> Bool {
        guard let surname = name.split(separator: " ").last else { return false }
        return title.localizedCaseInsensitiveContains(surname)
    }

    // MARK: - Open Library

    private static func openLibrary(_ name: String) async -> AuthorInfo? {
        var components = URLComponents(string: "https://openlibrary.org/search/authors.json")!
        components.queryItems = [.init(name: "q", value: name), .init(name: "limit", value: "1")]
        guard let searchURL = components.url,
              let search = await getJSON(searchURL),
              let doc = (search["docs"] as? [[String: Any]])?.first,
              let key = doc["key"] as? String,
              let foundName = doc["name"] as? String, sharesSurname(foundName, name),
              let detailURL = URL(string: "https://openlibrary.org/authors/\(key).json"),
              let detail = await getJSON(detailURL) else { return nil }

        // `bio` is either a plain string or {"type": ..., "value": ...}.
        let bio: String
        if let text = detail["bio"] as? String { bio = text }
        else if let object = detail["bio"] as? [String: Any], let text = object["value"] as? String { bio = text }
        else { bio = "" }

        var info = AuthorInfo(name: name)
        let birth = detail["birth_date"] as? String ?? ""
        let death = detail["death_date"] as? String ?? ""
        info.tagline = [birth, death].filter { !$0.isEmpty }.joined(separator: " – ")
        info.bio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        info.sourceName = "Open Library"
        info.sourceURL = URL(string: "https://openlibrary.org/authors/\(key)")
        // `default=false` makes the server answer 404 instead of a blank image when there's no photo.
        info.photoURL = URL(string: "https://covers.openlibrary.org/a/olid/\(key)-L.jpg?default=false")
        return (info.bio.isEmpty && info.tagline.isEmpty) ? nil : info
    }

    // MARK: - Networking

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        // Wikipedia asks API clients to identify themselves; a generic name is enough.
        request.setValue("BOOKS-library-app/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func getJSON(_ url: URL) async -> [String: Any]? {
        guard let (data, response) = try? await session.data(for: request(url)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

/// Keeps `Author` records in step with the books' author names.
@MainActor
enum AuthorStore {
    /// Makes sure each author of `book` has a record, fetching details for any that haven't been looked up.
    static func ensureAuthors(for book: Book, in context: ModelContext) async {
        for name in book.authorList.prefix(3) {
            let existing = (try? context.fetch(FetchDescriptor<Author>()))?
                .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            let author = existing ?? Author(name: name)
            if existing == nil { context.insert(author) }
            guard author.fetchedAt == nil else { continue }
            await refresh(author, bookTitle: book.title)
        }
    }

    /// Looks the author up again and stores whatever was found.
    static func refresh(_ author: Author, bookTitle: String = "") async {
        let info = await AuthorLookupService.lookup(name: author.name, bookTitle: bookTitle)
        var photo: Data?
        if let url = info?.photoURL { photo = await AuthorLookupService.photo(from: url) }
        author.tagline = info?.tagline ?? ""
        author.bio = info?.bio ?? ""
        author.sourceName = info?.sourceName ?? ""
        author.sourceURLString = info?.sourceURL?.absoluteString ?? ""
        author.photoData = photo
        // Recorded even when nothing was found, so we don't retry on every visit.
        author.fetchedAt = .now
    }
}
