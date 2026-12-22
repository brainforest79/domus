import Foundation

// MARK: - Models

/// Vinyl details gathered from online sources. An "empty" field is "", [] or nil.
nonisolated struct VinylMetadata: Equatable, Sendable {
    var title = ""
    var artist = ""
    var label = ""
    var year: Int?
    var genres: [String] = []
    var catalogNumber = ""
    var barcode = ""
    var sizeInches: Int?
    var speedRPM: Int?
    /// Number of discs; nil when unknown.
    var discCount: Int?
    var pressing = ""
    var coverURL: URL?
    var tracks: [VinylTrack] = []
    /// Discogs release number, the digits of codes like [r23966828].
    var discogsID: Int?

    /// Copies values from `other` into fields that are still empty.
    mutating func fill(from other: VinylMetadata) {
        if title.isEmpty { title = other.title }
        if artist.isEmpty { artist = other.artist }
        if label.isEmpty { label = other.label }
        if year == nil { year = other.year }
        if genres.isEmpty { genres = other.genres }
        if catalogNumber.isEmpty { catalogNumber = other.catalogNumber }
        if barcode.isEmpty { barcode = other.barcode }
        if sizeInches == nil { sizeInches = other.sizeInches }
        if speedRPM == nil { speedRPM = other.speedRPM }
        if discCount == nil { discCount = other.discCount }
        if pressing.isEmpty { pressing = other.pressing }
        if coverURL == nil { coverURL = other.coverURL }
        if tracks.isEmpty { tracks = other.tracks }
        if discogsID == nil { discogsID = other.discogsID }
    }

    /// Names of the fields that differ from `old`, for status messages like "label, year".
    func changedFields(from old: VinylMetadata) -> [String] {
        var names = [String]()
        if title != old.title { names.append("title") }
        if artist != old.artist { names.append("artist") }
        if label != old.label { names.append("label") }
        if year != old.year { names.append("year") }
        if genres != old.genres { names.append("genres") }
        if catalogNumber != old.catalogNumber { names.append("catalog number") }
        if barcode != old.barcode { names.append("barcode") }
        if sizeInches != old.sizeInches { names.append("size") }
        if speedRPM != old.speedRPM { names.append("speed") }
        if discCount != old.discCount { names.append("discs") }
        if pressing != old.pressing { names.append("pressing") }
        if tracks != old.tracks { names.append("tracks") }
        if discogsID != old.discogsID { names.append("Discogs ID") }
        return names
    }

    /// "12\" · 33 RPM · 2 discs", for the parts that are known.
    var formatSummary: String {
        var parts = [String]()
        if let sizeInches { parts.append("\(sizeInches)\"") }
        if let speedRPM { parts.append("\(speedRPM) RPM") }
        if let discCount, discCount > 1 { parts.append("\(discCount) discs") }
        return parts.joined(separator: " · ")
    }
}

/// One possible match from a lookup source.
nonisolated struct VinylCandidate: Identifiable, Sendable {
    let id = UUID()
    var metadata: VinylMetadata
    var sourceName: String
    /// The release's page on the source's website.
    var sourceURL: URL?
    /// API URL for the full release record, when the source needs a second request for details.
    var detailURL: URL?
}

/// What to search for. Empty fields are ignored.
nonisolated struct VinylLookupQuery: Sendable {
    var barcode = ""
    var catalogNumber = ""
    var artist = ""
    var title = ""
    /// A Discogs release code as people write it: "r23966828", "[r23966828]", "23966828" or a release URL.
    var discogsID = ""

    /// The release number inside `discogsID`, or nil if there isn't one. A Discogs code such as
    /// "[r4784982]" pasted into the barcode field by mistake is recognised too.
    var parsedDiscogsID: Int? {
        if let digits = discogsID.range(of: #"\d+"#, options: .regularExpression) { return Int(discogsID[digits]) }
        return Self.releaseCode(in: barcode)
    }

    /// The number in text that is only a Discogs code: "r4784982" or "[r4784982]".
    private static func releaseCode(in text: String) -> Int? {
        text.wholeMatch(of: /\s*\[?\s*[rR](\d+)\s*\]?\s*/).flatMap { Int($0.1) }
    }

    /// Digits of the barcode field; empty when that field actually holds a Discogs code.
    var trimmedBarcode: String { Self.releaseCode(in: barcode) == nil ? barcode.filter { $0.isNumber } : "" }

    /// The barcode as given plus its other spelling. A 12-digit UPC-A and the 13-digit EAN-13 with a
    /// leading 0 are the same code, but a source may have stored either one.
    var barcodeVariants: [String] {
        let code = trimmedBarcode
        if code.count == 13, code.hasPrefix("0") { return [code, String(code.dropFirst())] }
        if code.count == 12 { return [code, "0" + code] }
        return code.isEmpty ? [] : [code]
    }
    var trimmedCatalogNumber: String { catalogNumber.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedArtist: String { artist.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// True when there is anything to search with: a Discogs ID, barcode, catalog number, artist or title.
    var isSearchable: Bool {
        parsedDiscogsID != nil || !trimmedBarcode.isEmpty || !trimmedCatalogNumber.isEmpty || !trimmedArtist.isEmpty || !trimmedTitle.isEmpty
    }
}

/// A place that can look up vinyl releases. Phase 2 adds AI agents as more sources.
nonisolated protocol VinylLookupSource: Sendable {
    var name: String { get }
    func search(_ query: VinylLookupQuery) async throws -> [VinylCandidate]
    /// Fetches the complete record for a candidate this source returned. Defaults to the candidate's own data.
    func details(for candidate: VinylCandidate) async throws -> VinylMetadata
}

extension VinylLookupSource {
    nonisolated func details(for candidate: VinylCandidate) async throws -> VinylMetadata { candidate.metadata }
}

/// Why a lookup source couldn't answer, in words the user can act on.
nonisolated enum VinylLookupError: LocalizedError {
    case http(status: Int, source: String)
    case missingToken(source: String)

    var errorDescription: String? {
        switch self {
        case .http(401, let source):
            "\(source) rejected the request. Check the token in Settings ▸ Lookup."
        case .http(429, let source), .http(503, let source):
            "\(source) has temporarily limited lookups (too many requests). Try again in a moment."
        case .http(let status, let source):
            "\(source) isn't responding properly (error \(status))."
        case .missingToken(let source):
            "\(source) needs an API token. Add one in Settings ▸ Lookup."
        }
    }
}

// MARK: - Networking helpers

nonisolated enum VinylHTTP {
    /// MusicBrainz asks every client to identify itself with a way to reach the maintainer.
    /// Replace the URL with your own contact page before shipping.
    static let userAgent = "Domus/1.0 ( https://example.com/domus )"

    /// Fetches a URL, rejecting non-2xx responses so quota errors don't look like "no results".
    static func data(from url: URL, source: String, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw VinylLookupError.http(status: status, source: source)
        }
        return data
    }

    /// Downloads an image (following redirects, as the Cover Art Archive does). Nil on any failure.
    static func image(from url: URL) async -> Data? {
        guard let data = try? await Self.data(from: url, source: "Cover download"),
              let size = ImageTools.pixelSize(data), size.width > 60, size.height > 60 else { return nil }
        return data
    }

    /// Spaces requests out, so a source's rate limit is respected even across several searches.
    actor Throttle {
        private let interval: TimeInterval
        private var nextSlot = Date.distantPast

        init(interval: TimeInterval) { self.interval = interval }

        func wait() async {
            // Reserve the slot before sleeping, so concurrent callers queue up behind each other.
            let now = Date.now
            let slot = max(now, nextSlot)
            nextSlot = slot.addingTimeInterval(interval)
            let delay = slot.timeIntervalSince(now)
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        }
    }
}

/// Parses format descriptions such as `12"`, `33 ⅓ RPM` or `45 RPM`.
nonisolated enum VinylFormatParser {
    static func size(in parts: [String]) -> Int? {
        for part in parts {
            let text = part.trimmingCharacters(in: .whitespaces)
            if let range = text.range(of: #"(^|\s)(7|10|12)(\"|”|″)"#, options: .regularExpression) {
                let number = text[range].filter { $0.isNumber }
                if let size = Int(number) { return size }
            }
        }
        return nil
    }

    static func speed(in parts: [String]) -> Int? {
        for part in parts where part.uppercased().contains("RPM") {
            let digits = part.prefix { $0.isNumber }
            if let speed = Int(digits), [33, 45, 78].contains(speed) { return speed }
        }
        return nil
    }

    static func year(from text: String?) -> Int? {
        guard let text, let match = text.range(of: #"\d{4}"#, options: .regularExpression) else { return nil }
        return Int(text[match])
    }
}

// MARK: - MusicBrainz

/// Searches MusicBrainz releases; covers come from the Cover Art Archive.
nonisolated struct MusicBrainzSource: VinylLookupSource {
    let name = "MusicBrainz"

    /// MusicBrainz allows about one request per second per IP address.
    private static let throttle = VinylHTTP.Throttle(interval: 1.1)

    private struct Response: Decodable {
        struct Release: Decodable {
            struct Credit: Decodable {
                struct Artist: Decodable { var name: String? }
                var name: String?
                var joinphrase: String?
                var artist: Artist?
            }
            struct LabelInfo: Decodable {
                struct Label: Decodable { var name: String? }
                var catalogNumber: String?
                var label: Label?
                enum CodingKeys: String, CodingKey { case catalogNumber = "catalog-number", label }
            }
            struct Medium: Decodable { var format: String? }

            var id: String
            var title: String?
            var disambiguation: String?
            var date: String?
            var barcode: String?
            var artistCredit: [Credit]?
            var labelInfo: [LabelInfo]?
            var media: [Medium]?
            enum CodingKeys: String, CodingKey {
                case id, title, disambiguation, date, barcode, media
                case artistCredit = "artist-credit", labelInfo = "label-info"
            }
        }
        var releases: [Release]?
    }

    func search(_ query: VinylLookupQuery) async throws -> [VinylCandidate] {
        // Most specific first; later searches only run when the earlier ones find nothing.
        var searches = [String]()
        if !query.barcodeVariants.isEmpty {
            searches.append("(" + query.barcodeVariants.map { "barcode:\($0)" }.joined(separator: " OR ") + ")")
        }
        if !query.trimmedCatalogNumber.isEmpty { searches.append("catno:\(Self.quoted(query.trimmedCatalogNumber))") }
        var byName = [String]()
        if !query.trimmedArtist.isEmpty { byName.append("artist:\(Self.quoted(query.trimmedArtist))") }
        if !query.trimmedTitle.isEmpty { byName.append("release:\(Self.quoted(query.trimmedTitle))") }
        if !byName.isEmpty { searches.append(byName.joined(separator: " AND ")) }

        var lastError: Error?
        for search in searches {
            do {
                let found = try await run(search)
                if !found.isEmpty { return found }
            } catch { lastError = error }
        }
        if let lastError { throw lastError }
        return []
    }

    /// Wraps a value in quotes for the Lucene query syntax, escaping the characters that matter.
    private static func quoted(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private func run(_ luceneQuery: String) async throws -> [VinylCandidate] {
        guard var components = URLComponents(string: "https://musicbrainz.org/ws/2/release") else { return [] }
        components.queryItems = [URLQueryItem(name: "query", value: luceneQuery),
                                 URLQueryItem(name: "fmt", value: "json"),
                                 URLQueryItem(name: "limit", value: "25")]
        guard let url = components.url else { return [] }

        await Self.throttle.wait()
        let data = try await VinylHTTP.data(from: url, source: name)
        let releases = try JSONDecoder().decode(Response.self, from: data).releases ?? []

        let mapped = releases.compactMap { release -> (candidate: VinylCandidate, isVinyl: Bool)? in
            guard let title = release.title, !title.isEmpty else { return nil }
            var metadata = VinylMetadata()
            metadata.title = title
            metadata.artist = (release.artistCredit ?? []).map { ($0.name ?? $0.artist?.name ?? "") + ($0.joinphrase ?? "") }.joined()
            metadata.label = release.labelInfo?.compactMap { $0.label?.name }.first ?? ""
            metadata.catalogNumber = release.labelInfo?.compactMap { $0.catalogNumber }.first ?? ""
            metadata.year = VinylFormatParser.year(from: release.date)
            metadata.barcode = release.barcode ?? ""
            metadata.pressing = release.disambiguation ?? ""
            metadata.coverURL = URL(string: "https://coverartarchive.org/release/\(release.id)/front-500")

            // Medium formats look like `12" Vinyl`. MusicBrainz doesn't record the speed.
            let vinylFormats = (release.media ?? []).compactMap(\.format).filter { $0.localizedCaseInsensitiveContains("vinyl") }
            if !vinylFormats.isEmpty {
                metadata.sizeInches = VinylFormatParser.size(in: vinylFormats)
                metadata.discCount = vinylFormats.count
            }
            let candidate = VinylCandidate(metadata: metadata, sourceName: name,
                                           sourceURL: URL(string: "https://musicbrainz.org/release/\(release.id)"),
                                           detailURL: URL(string: "https://musicbrainz.org/ws/2/release/\(release.id)?inc=recordings&fmt=json"))
            return (candidate, !vinylFormats.isEmpty)
        }
        // Prefer vinyl releases; fall back to everything when none of them is vinyl.
        let vinyl = mapped.filter(\.isVinyl)
        return (vinyl.isEmpty ? mapped : vinyl).map(\.candidate)
    }

    private struct TrackResponse: Decodable {
        struct Medium: Decodable {
            struct Track: Decodable { var number: String?; var title: String?; var length: Int? }
            var format: String?
            var tracks: [Track]?
        }
        var media: [Medium]?
    }

    /// Fetches the tracklist (a second request, only for the release the user picked).
    func details(for candidate: VinylCandidate) async throws -> VinylMetadata {
        guard let url = candidate.detailURL else { return candidate.metadata }
        await Self.throttle.wait()
        let data = try await VinylHTTP.data(from: url, source: name)
        let media = try JSONDecoder().decode(TrackResponse.self, from: data).media ?? []

        // Use the vinyl discs when there are any (a release can also contain a CD or a download card).
        let vinyl = media.filter { $0.format?.localizedCaseInsensitiveContains("vinyl") == true }
        var metadata = candidate.metadata
        metadata.tracks = (vinyl.isEmpty ? media : vinyl).flatMap { $0.tracks ?? [] }.compactMap { track in
            guard let title = track.title, !title.isEmpty else { return nil }
            // `length` is in milliseconds; `number` is the printed position, e.g. "A1".
            return VinylTrack(position: track.number ?? "", title: title, durationSeconds: track.length.map { ($0 + 500) / 1000 })
        }
        return metadata
    }
}

// MARK: - Discogs

/// Searches the Discogs database. Needs a personal access token, stored in the Keychain.
nonisolated struct DiscogsSource: VinylLookupSource {
    let name = "Discogs"
    static let tokenAccount = "discogsToken"

    /// Discogs allows 60 authenticated requests a minute.
    private static let throttle = VinylHTTP.Throttle(interval: 1.0)

    /// Decodes a JSON string or number as text; Discogs uses both for the same field.
    private struct Loose: Decodable {
        let text: String
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) { text = string }
            else if let number = try? container.decode(Int.self) { text = String(number) }
            else { text = "" }
        }
    }

    private struct SearchResponse: Decodable {
        struct Result: Decodable {
            var id: Int
            var title: String?
            var year: Loose?
            var format: [String]?
            var label: [String]?
            var catno: String?
            var barcode: [String]?
            var genre: [String]?
            var style: [String]?
            var cover_image: String?
            var thumb: String?
            var uri: String?
            var resource_url: String?
        }
        var results: [Result]?
    }

    private struct ReleaseResponse: Decodable {
        struct Artist: Decodable { var name: String?; var join: String? }
        struct Label: Decodable { var name: String?; var catno: String? }
        struct Format: Decodable { var name: String?; var qty: Loose?; var descriptions: [String]?; var text: String? }
        struct Image: Decodable { var type: String?; var uri: String? }
        struct Identifier: Decodable { var type: String?; var value: String? }
        struct Track: Decodable {
            var position: String?
            var type_: String?
            var title: String?
            var duration: String?
            var sub_tracks: [Track]?
        }
        var id: Int?
        var title: String?
        var year: Loose?
        var uri: String?
        var tracklist: [Track]?
        var artists: [Artist]?
        var labels: [Label]?
        var formats: [Format]?
        var genres: [String]?
        var styles: [String]?
        var images: [Image]?
        var identifiers: [Identifier]?
    }

    private func authHeaders() throws -> [String: String] {
        guard let token = Keychain.string(for: Self.tokenAccount), !token.isEmpty else {
            throw VinylLookupError.missingToken(source: name)
        }
        return ["Authorization": "Discogs token=\(token)"]
    }

    func search(_ query: VinylLookupQuery) async throws -> [VinylCandidate] {
        let headers = try authHeaders()

        // A release ID names exactly one release, so look it up directly. If that fails (typo, wrong
        // ID) the other fields below are still tried.
        var directError: Error?
        if let id = query.parsedDiscogsID, let url = URL(string: "https://api.discogs.com/releases/\(id)") {
            do {
                let metadata = try await fetchRelease(url, fallback: VinylMetadata(discogsID: id))
                return [VinylCandidate(metadata: metadata, sourceName: name,
                                       sourceURL: URL(string: "https://www.discogs.com/release/\(id)"))]
            } catch { directError = error }
        }

        // Discogs ANDs all parameters, so try the most specific search first and fall back.
        var searches = [[URLQueryItem]]()
        // Discogs matches barcodes exactly, so each spelling is its own search.
        for code in query.barcodeVariants { searches.append([URLQueryItem(name: "barcode", value: code)]) }
        if !query.trimmedCatalogNumber.isEmpty { searches.append([URLQueryItem(name: "catno", value: query.trimmedCatalogNumber)]) }
        var byName = [URLQueryItem]()
        if !query.trimmedArtist.isEmpty { byName.append(URLQueryItem(name: "artist", value: query.trimmedArtist)) }
        if !query.trimmedTitle.isEmpty { byName.append(URLQueryItem(name: "release_title", value: query.trimmedTitle)) }
        if !byName.isEmpty { searches.append(byName) }

        var lastError: Error?
        for items in searches {
            do {
                let found = try await run(items, headers: headers)
                if !found.isEmpty { return found }
            } catch { lastError = error }
        }
        if let lastError = lastError ?? (searches.isEmpty ? directError : nil) { throw lastError }
        return []
    }

    private func run(_ items: [URLQueryItem], headers: [String: String]) async throws -> [VinylCandidate] {
        guard var components = URLComponents(string: "https://api.discogs.com/database/search") else { return [] }
        components.queryItems = [URLQueryItem(name: "type", value: "release"),
                                 URLQueryItem(name: "format", value: "Vinyl"),
                                 URLQueryItem(name: "per_page", value: "25")] + items
        guard let url = components.url else { return [] }

        await Self.throttle.wait()
        let data = try await VinylHTTP.data(from: url, source: name, headers: headers)
        let results = try JSONDecoder().decode(SearchResponse.self, from: data).results ?? []

        return results.compactMap { result in
            guard let fullTitle = result.title, !fullTitle.isEmpty else { return nil }
            // Search results combine both as "Artist - Title".
            var metadata = VinylMetadata()
            metadata.discogsID = result.id
            if let split = fullTitle.range(of: " - ") {
                metadata.artist = Self.cleanArtist(String(fullTitle[..<split.lowerBound]))
                metadata.title = String(fullTitle[split.upperBound...])
            } else {
                metadata.title = fullTitle
            }
            metadata.label = result.label?.first ?? ""
            metadata.catalogNumber = result.catno ?? ""
            metadata.year = VinylFormatParser.year(from: result.year?.text)
            metadata.barcode = (result.barcode ?? []).map { $0.filter(\.isNumber) }.first { !$0.isEmpty } ?? ""
            metadata.genres = Self.unique((result.genre ?? []) + (result.style ?? []))
            let formats = result.format ?? []
            metadata.sizeInches = VinylFormatParser.size(in: formats)
            metadata.speedRPM = VinylFormatParser.speed(in: formats)
            metadata.coverURL = (result.cover_image ?? result.thumb).flatMap { $0.isEmpty ? nil : URL(string: $0) }
            return VinylCandidate(metadata: metadata, sourceName: name,
                                  sourceURL: result.uri.flatMap { Self.pageURL($0) },
                                  detailURL: result.resource_url.flatMap(URL.init(string:)))
        }
    }

    /// Fetches `/releases/{id}` for the release the user picked: disc count, pressing notes, full artwork.
    func details(for candidate: VinylCandidate) async throws -> VinylMetadata {
        guard let url = candidate.detailURL else { return candidate.metadata }
        return try await fetchRelease(url, fallback: candidate.metadata)
    }

    /// Downloads one release record. `fallback` supplies anything the record itself lacks (e.g. the cover).
    private func fetchRelease(_ url: URL, fallback: VinylMetadata) async throws -> VinylMetadata {
        let headers = try authHeaders()
        await Self.throttle.wait()
        let data = try await VinylHTTP.data(from: url, source: name, headers: headers)
        let release = try JSONDecoder().decode(ReleaseResponse.self, from: data)

        var metadata = VinylMetadata()
        metadata.discogsID = release.id
        metadata.title = release.title ?? ""
        metadata.artist = Self.cleanArtist((release.artists ?? []).map { ($0.name ?? "") + ($0.join.map { " \($0) " } ?? "") }.joined())
        metadata.label = release.labels?.compactMap(\.name).first ?? ""
        metadata.catalogNumber = release.labels?.compactMap(\.catno).first { !$0.isEmpty && $0.lowercased() != "none" } ?? ""
        metadata.year = VinylFormatParser.year(from: release.year?.text)
        metadata.genres = Self.unique((release.genres ?? []) + (release.styles ?? []))
        metadata.barcode = (release.identifiers ?? [])
            .first { $0.type?.lowercased() == "barcode" }?.value?.filter(\.isNumber) ?? ""

        if let format = release.formats?.first(where: { $0.name?.lowercased() == "vinyl" }) ?? release.formats?.first {
            let descriptions = format.descriptions ?? []
            metadata.sizeInches = VinylFormatParser.size(in: descriptions)
            metadata.speedRPM = VinylFormatParser.speed(in: descriptions)
            metadata.discCount = format.qty.flatMap { Int($0.text) }
            // Keep the notes that describe this pressing; size, speed and type are stored separately.
            let skipped: Set<String> = ["lp", "ep", "album", "single", "maxi-single", "mini-album"]
            let notes = descriptions.filter {
                VinylFormatParser.size(in: [$0]) == nil && VinylFormatParser.speed(in: [$0]) == nil && !skipped.contains($0.lowercased())
            }
            metadata.pressing = Self.unique([format.text ?? ""] + notes).joined(separator: ", ")
        }
        metadata.coverURL = (release.images?.first { $0.type == "primary" } ?? release.images?.first)?.uri
            .flatMap { $0.isEmpty ? nil : URL(string: $0) }

        metadata.tracks = Self.tracks(from: release.tracklist ?? [])

        metadata.fill(from: fallback)
        return metadata
    }

    /// Keeps real tracks (not headings), flattening index tracks such as a suite with movements.
    private static func tracks(from entries: [ReleaseResponse.Track]) -> [VinylTrack] {
        entries.flatMap { entry -> [VinylTrack] in
            if let nested = entry.sub_tracks, !nested.isEmpty { return tracks(from: nested) }
            guard entry.type_ == nil || entry.type_ == "track", let title = entry.title, !title.isEmpty else { return [] }
            let seconds = entry.duration.flatMap { $0.isEmpty ? nil : VinylTrack.seconds(from: $0) }
            return [VinylTrack(position: entry.position ?? "", title: title, durationSeconds: seconds)]
        }
    }

    /// Discogs separates artists that share a name with a number, e.g. "Prince (2)".
    private static func cleanArtist(_ name: String) -> String {
        name.replacingOccurrences(of: #" \(\d+\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Search results give a path such as `/release/123-Name`; make it a full link.
    private static func pageURL(_ uri: String) -> URL? {
        uri.hasPrefix("/") ? URL(string: "https://www.discogs.com" + uri) : URL(string: uri)
    }
}

// MARK: - Service

/// What a lookup found, plus anything the user should know about sources that didn't contribute.
nonisolated struct VinylLookupOutcome: Sendable {
    var candidates: [VinylCandidate] = []
    var notices: [String] = []
}

/// Runs every vinyl source in parallel and merges what they find.
nonisolated enum VinylLookupService {
    static let sources: [any VinylLookupSource] = [DiscogsSource(), MusicBrainzSource()]

    /// If one source fails the other's results are still returned (with a notice). Throws only when
    /// every source that was tried failed. A source without a token is skipped, not counted as a failure.
    static func search(_ query: VinylLookupQuery) async throws -> VinylLookupOutcome {
        let results = await withTaskGroup(of: (Int, Result<[VinylCandidate], Error>).self) { group in
            for (index, source) in sources.enumerated() {
                group.addTask {
                    do { return (index, .success(try await source.search(query))) }
                    catch { return (index, .failure(error)) }
                }
            }
            var all = [(Int, Result<[VinylCandidate], Error>)]()
            for await result in group { all.append(result) }
            return all.sorted { $0.0 < $1.0 } // Keep source order, whichever finished first.
        }

        var outcome = VinylLookupOutcome()
        var failures = [Error]()
        var succeeded = 0
        for (index, result) in results {
            switch result {
            case .success(let found):
                succeeded += 1
                outcome.candidates += found
            case .failure(VinylLookupError.missingToken(let source)):
                outcome.notices.append("\(source) was skipped because no API token is set. Add one in Settings ▸ Lookup to include its results.")
            case .failure(let error):
                failures.append(error)
                outcome.notices.append("\(sources[index].name) couldn't be reached: \(error.localizedDescription)")
            }
        }
        if succeeded == 0, let failure = failures.first { throw failure }
        outcome.candidates = deduplicated(outcome.candidates)
        return outcome
    }

    /// The chosen release's details, plus anything the user should be told about how they were obtained.
    struct Details: Sendable {
        var metadata: VinylMetadata
        var notices: [String] = []
    }

    /// Fetches the full record for the chosen candidate. If that fails the search data is used and a
    /// notice says so. When the result still has gaps (genres, speed, tracks, Discogs ID) and the
    /// release has a barcode or catalog number, the matching Discogs release is used to fill them.
    static func details(for candidate: VinylCandidate) async -> Details {
        var result = Details(metadata: candidate.metadata)
        if let source = sources.first(where: { $0.name == candidate.sourceName }) {
            do {
                result.metadata = try await source.details(for: candidate)
            } catch {
                result.notices.append("The full details from \(source.name) couldn't be loaded (\(error.localizedDescription)); only the search data was used.")
            }
        }

        let discogs = DiscogsSource()
        let metadata = result.metadata
        let hasGaps = metadata.genres.isEmpty || metadata.speedRPM == nil || metadata.discogsID == nil || metadata.tracks.isEmpty
        // Only an identifier-based match is trusted; matching by name could pick another pressing.
        let query = VinylLookupQuery(barcode: metadata.barcode, catalogNumber: metadata.catalogNumber)
        guard candidate.sourceName != discogs.name, hasGaps, query.isSearchable else { return result }

        // Enrichment is optional: no token, no match, or an error just leaves the result as it is.
        guard let match = try? await discogs.search(query).first else { return result }
        let full = (try? await discogs.details(for: match)) ?? match.metadata
        let before = result.metadata
        result.metadata.fill(from: full)
        let added = result.metadata.changedFields(from: before)
        if !added.isEmpty { result.notices.append("Also added \(added.joined(separator: ", ")) from Discogs.") }
        return result
    }

    /// Candidates with the same barcode + catalog number are one release; the first one wins
    /// and borrows any details the duplicate has that it lacks.
    private static func deduplicated(_ candidates: [VinylCandidate]) -> [VinylCandidate] {
        var kept = [VinylCandidate]()
        var indexByKey = [String: Int]()
        for candidate in candidates {
            let metadata = candidate.metadata
            // Leading zeros are ignored: UPC-A and EAN-13 spellings of one code must match.
            let barcode = String(metadata.barcode.filter(\.isNumber).drop { $0 == "0" })
            let catalog = metadata.catalogNumber.filter { $0.isLetter || $0.isNumber }.lowercased()
            // Without either identifier there is nothing reliable to compare.
            guard !barcode.isEmpty || !catalog.isEmpty else { kept.append(candidate); continue }
            let key = barcode + "|" + catalog
            if let existing = indexByKey[key] {
                kept[existing].metadata.fill(from: metadata)
            } else {
                indexByKey[key] = kept.count
                kept.append(candidate)
            }
        }
        return kept
    }

    /// Downloads a cover image with the lookup User-Agent, ready to store.
    static func coverData(from url: URL) async -> Data? {
        guard let data = await VinylHTTP.image(from: url) else { return nil }
        return ImageTools.normalized(data)
    }
}
