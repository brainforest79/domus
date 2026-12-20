import Foundation
import Compression
import SwiftData

// MARK: - Errors

nonisolated enum EPUBError: LocalizedError {
    case notAZip
    case corrupt
    case missingPackage
    case noContent
    case unsupportedCompression

    var errorDescription: String? {
        switch self {
        case .notAZip: "This file isn't a valid EPUB (it isn't a ZIP archive)."
        case .corrupt: "This EPUB appears to be damaged."
        case .missingPackage: "This EPUB has no readable book description (OPF)."
        case .noContent: "This EPUB doesn't contain any readable chapters."
        case .unsupportedCompression: "This EPUB uses a compression method that isn't supported."
        }
    }
}

// MARK: - ZIP

/// Minimal read-only ZIP reader (stored + deflate entries), enough for EPUB files.
nonisolated struct ZipArchive: Sendable {
    struct Entry: Sendable {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let offset: Int
    }

    private let data: Data
    private(set) var entries: [String: Entry] = [:]
    private(set) var orderedNames: [String] = []

    init(data: Data) throws {
        self.data = data
        guard data.count >= 22 else { throw EPUBError.notAZip }

        // The end-of-central-directory record sits at the very end (followed by an optional comment).
        var pos = data.count - 22
        let lowest = max(0, data.count - 22 - 65535)
        while pos >= lowest, data.u32(at: pos) != 0x06054b50 { pos -= 1 }
        guard pos >= lowest else { throw EPUBError.notAZip }

        let count = Int(data.u16(at: pos + 10))
        var p = Int(data.u32(at: pos + 16))
        for _ in 0..<count {
            guard p + 46 <= data.count, data.u32(at: p) == 0x02014b50 else { throw EPUBError.corrupt }
            let nameLength = Int(data.u16(at: p + 28))
            let extraLength = Int(data.u16(at: p + 30))
            let commentLength = Int(data.u16(at: p + 32))
            guard p + 46 + nameLength <= data.count else { throw EPUBError.corrupt }
            let name = String(decoding: data.subdata(in: (p + 46)..<(p + 46 + nameLength)), as: UTF8.self)
            let entry = Entry(
                name: name,
                method: data.u16(at: p + 10),
                compressedSize: Int(data.u32(at: p + 20)),
                size: Int(data.u32(at: p + 24)),
                offset: Int(data.u32(at: p + 42))
            )
            entries[name] = entry
            orderedNames.append(name)
            p += 46 + nameLength + extraLength + commentLength
        }
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func read(_ name: String) throws -> Data {
        guard let entry = entries[name] else { throw EPUBError.corrupt }
        let header = entry.offset
        guard header + 30 <= data.count, data.u32(at: header) == 0x04034b50 else { throw EPUBError.corrupt }
        let start = header + 30 + Int(data.u16(at: header + 26)) + Int(data.u16(at: header + 28))
        let end = start + entry.compressedSize
        guard start <= end, end <= data.count else { throw EPUBError.corrupt }
        let packed = data.subdata(in: start..<end)

        switch entry.method {
        case 0:
            return packed
        case 8:
            if entry.size == 0 || packed.isEmpty { return Data() }
            var output = Data(count: entry.size)
            let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                packed.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!, entry.size,
                        src.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                        nil, COMPRESSION_ZLIB)
                }
            }
            guard written == entry.size else { throw EPUBError.corrupt }
            return output
        default:
            throw EPUBError.unsupportedCompression
        }
    }

    /// Writes every file into `directory`, refusing any path that would escape it.
    func extract(to directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in orderedNames where !name.hasSuffix("/") {
            let parts = name.split(separator: "/", omittingEmptySubsequences: true)
            guard !parts.contains(".."), !name.hasPrefix("/") else { continue }
            let target = parts.reduce(directory) { $0.appendingPathComponent(String($1)) }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try read(name).write(to: target)
        }
    }
}

private extension Data {
    nonisolated func u16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        return withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    }

    nonisolated func u32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        return withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }
}

// MARK: - Package

nonisolated struct EPUBPackage: Sendable {
    struct TOCEntry: Identifiable, Sendable {
        let id: Int
        let title: String
        let spineIndex: Int
    }

    var title = ""
    var authors: [String] = []
    var publisher = ""
    var language = ""
    var summary = ""
    var year: Int?
    var subjects: [String] = []
    var identifiers: [String] = []
    /// Archive path of the cover image, if the book declares one.
    var coverPath: String?
    /// Archive paths of the reading-order documents.
    var spine: [String] = []
    var toc: [TOCEntry] = []

    /// Title of the table-of-contents entry that covers the given chapter.
    func chapterTitle(at index: Int) -> String {
        toc.last { $0.spineIndex <= index }?.title ?? "Chapter \(index + 1)"
    }

    static func parse(_ archive: ZipArchive) throws -> EPUBPackage {
        // 1. META-INF/container.xml points at the OPF package document.
        guard archive.contains("META-INF/container.xml"),
              let container = String(data: try archive.read("META-INF/container.xml"), encoding: .utf8),
              let match = try? NSRegularExpression(pattern: #"full-path\s*=\s*["']([^"']+)["']"#)
                  .firstMatch(in: container, range: NSRange(container.startIndex..., in: container)),
              let range = Range(match.range(at: 1), in: container) else { throw EPUBError.missingPackage }
        let opfPath = EPUBPath.resolve(String(container[range]), relativeTo: "")
        guard archive.contains(opfPath) else { throw EPUBError.missingPackage }

        // 2. Parse the OPF: metadata, manifest and spine.
        let opf = OPFParser()
        let xml = XMLParser(data: try archive.read(opfPath))
        xml.delegate = opf
        xml.parse()
        let opfDirectory = EPUBPath.directory(of: opfPath)

        var package = EPUBPackage()
        package.title = opf.metadata["title"]?.first ?? ""
        package.authors = opf.metadata["creator"] ?? []
        package.publisher = opf.metadata["publisher"]?.first ?? ""
        package.language = opf.metadata["language"]?.first ?? ""
        package.summary = EPUBPackage.plainText(opf.metadata["description"]?.first ?? "")
        package.subjects = opf.metadata["subject"] ?? []
        package.identifiers = opf.metadata["identifier"] ?? []
        if let date = opf.metadata["date"]?.first, let year = Int(date.prefix(4)) { package.year = year }

        for ref in opf.spine {
            guard let item = opf.manifest[ref], !item.type.hasPrefix("image/") else { continue }
            let path = EPUBPath.resolve(item.href, relativeTo: opfDirectory)
            if archive.contains(path) { package.spine.append(path) }
        }
        guard !package.spine.isEmpty else { throw EPUBError.noContent }

        // 3. Cover image: EPUB 3 property first, then the EPUB 2 <meta name="cover">, then a guess.
        let images = opf.manifest.values.filter { $0.type.hasPrefix("image/") }
        let cover = images.first { $0.properties.contains("cover-image") }
            ?? opf.coverID.flatMap { opf.manifest[$0] }
            ?? images.first { $0.id.lowercased().contains("cover") }
        if let cover { package.coverPath = EPUBPath.resolve(cover.href, relativeTo: opfDirectory) }

        // 4. Table of contents: EPUB 3 nav document, or the EPUB 2 NCX.
        let tocItem = opf.manifest.values.first { $0.properties.contains("nav") }
            ?? opf.tocID.flatMap { opf.manifest[$0] }
        if let tocItem {
            let tocPath = EPUBPath.resolve(tocItem.href, relativeTo: opfDirectory)
            if archive.contains(tocPath) {
                let nav = NavParser()
                let navXML = XMLParser(data: try archive.read(tocPath))
                navXML.delegate = nav
                navXML.parse()
                let tocDirectory = EPUBPath.directory(of: tocPath)
                var lastIndex = -1
                for (title, href) in nav.entries {
                    let path = EPUBPath.resolve(href, relativeTo: tocDirectory)
                    guard let index = package.spine.firstIndex(of: path), index != lastIndex else { continue }
                    lastIndex = index
                    package.toc.append(TOCEntry(id: package.toc.count, title: title, spineIndex: index))
                }
            }
        }
        return package
    }

    /// A passage of real book text starting near the given reading position, for previews.
    /// Skips over near-empty chapters (cover, title page) so there is something to show.
    static func excerpt(from data: Data, chapter: Int, fraction: Double, limit: Int = 1100) throws -> String {
        let archive = try ZipArchive(data: data)
        let package = try parse(archive)
        var index = min(max(chapter, 0), package.spine.count - 1)
        var start = fraction
        for _ in 0..<8 where index < package.spine.count {
            let html = String(decoding: try archive.read(package.spine[index]), as: UTF8.self)
            let text = paragraphs(fromHTML: html)
            if text.count > 400 || index == package.spine.count - 1 {
                var offset = text.index(text.startIndex, offsetBy: Int(Double(text.count) * min(max(start, 0), 0.95)))
                // Begin at a paragraph boundary so the passage doesn't open mid-sentence.
                if offset > text.startIndex, let boundary = text[offset...].range(of: "\n\n") { offset = boundary.upperBound }
                return String(text[offset...].prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            index += 1
            start = 0
        }
        return ""
    }

    /// Plain text of an XHTML chapter with paragraphs separated by blank lines.
    private static func paragraphs(fromHTML html: String) -> String {
        var text = html
        for pattern in ["<head[\\s\\S]*?</head>", "<script[\\s\\S]*?</script>", "<style[\\s\\S]*?</style>"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "</(p|div|h[1-6]|li|blockquote|tr)>|<br\\s*/?>", with: "\n\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = decodeEntities(text)
        let blocks = text.components(separatedBy: "\n\n").map {
            $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        return blocks.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        let named = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&nbsp;": " ",
                     "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…"]
        for (entity, value) in named { result = result.replacingOccurrences(of: entity, with: value) }
        guard let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") else { return result }
        let source = result as NSString
        var output = ""
        var cursor = 0
        for match in regex.matches(in: result, range: NSRange(location: 0, length: source.length)) {
            output += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let isHex = source.substring(with: match.range(at: 1)) == "x"
            if let code = UInt32(source.substring(with: match.range(at: 2)), radix: isHex ? 16 : 10), let scalar = Unicode.Scalar(code) {
                output.unicodeScalars.append(scalar)
            }
            cursor = match.range.location + match.range.length
        }
        return output + source.substring(from: cursor)
    }

    /// Strips markup from descriptions, which EPUBs often store as HTML.
    private static func plainText(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated enum EPUBPath {
    /// Resolves a (possibly percent-encoded, possibly fragment-carrying) href against a directory inside the archive.
    static func resolve(_ href: String, relativeTo directory: String) -> String {
        let withoutFragment = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? href
        let decoded = withoutFragment.removingPercentEncoding ?? withoutFragment
        var parts = decoded.hasPrefix("/") ? [] : directory.split(separator: "/").map(String.init)
        for component in decoded.split(separator: "/") {
            switch component {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(String(component))
            }
        }
        return parts.joined(separator: "/")
    }

    static func directory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }
}

// MARK: - XML parsing

private nonisolated final class OPFParser: NSObject, XMLParserDelegate {
    struct Item {
        let id: String
        let href: String
        let type: String
        let properties: String
    }

    var metadata: [String: [String]] = [:]
    var manifest: [String: Item] = [:]
    var spine: [String] = []
    var coverID: String?
    var tocID: String?

    private var inMetadata = false
    private var current: String?
    private var text = ""
    private static let collected: Set<String> = ["title", "creator", "publisher", "language", "description", "date", "subject", "identifier"]

    private func local(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init)?.lowercased() ?? name
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        switch local(elementName) {
        case "metadata":
            inMetadata = true
        case let name where inMetadata && Self.collected.contains(name):
            current = name
            text = ""
        case "meta":
            if attributes["name"] == "cover" { coverID = attributes["content"] }
        case "item":
            if let id = attributes["id"], let href = attributes["href"] {
                manifest[id] = Item(id: id, href: href, type: attributes["media-type"] ?? "", properties: attributes["properties"] ?? "")
            }
        case "spine":
            tocID = attributes["toc"]
        case "itemref":
            if let idref = attributes["idref"], attributes["linear"] != "no" { spine.append(idref) }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if current != nil { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = local(elementName)
        if name == "metadata" { inMetadata = false }
        if name == current {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { metadata[name, default: []].append(value) }
            current = nil
        }
    }
}

/// Reads (title, href) pairs from an EPUB 3 nav document or an EPUB 2 NCX file.
private nonisolated final class NavParser: NSObject, XMLParserDelegate {
    var entries: [(String, String)] = []

    private var inTocNav = false
    private var anchorHref: String?
    private var anchorText = ""
    private var inLabelText = false
    private var labelText = ""
    private var pendingLabel = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
        switch elementName.lowercased() {
        case "nav":
            let type = attributes["epub:type"] ?? attributes["type"] ?? ""
            inTocNav = type.contains("toc") || attributes["role"] == "doc-toc"
        case "a" where inTocNav:
            anchorHref = attributes["href"]
            anchorText = ""
        case "text":
            inLabelText = true
            labelText = ""
        case "content":
            if let src = attributes["src"] { entries.append((pendingLabel, src)) }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if anchorHref != nil { anchorText += string }
        if inLabelText { labelText += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName.lowercased() {
        case "nav":
            inTocNav = false
        case "a":
            if let href = anchorHref {
                let title = anchorText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !title.isEmpty { entries.append((title, href)) }
            }
            anchorHref = nil
        case "text":
            inLabelText = false
            pendingLabel = labelText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        default:
            break
        }
    }
}

// MARK: - Importing

/// Everything learned from an EPUB file at import time.
nonisolated struct EPUBImport: Sendable {
    let data: Data
    let package: EPUBPackage
    let cover: Data?

    /// Reads and parses an EPUB from disk. Safe to call off the main actor.
    static func read(from url: URL) throws -> EPUBImport {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let archive = try ZipArchive(data: data)
        let package = try EPUBPackage.parse(archive)
        var cover: Data?
        if let path = package.coverPath, let raw = try? archive.read(path) {
            cover = ImageTools.normalized(raw)
        }
        return EPUBImport(data: data, package: package, cover: cover)
    }

    /// Unpacks the book into a fresh temporary folder so a web view can load its files directly.
    static func unpack(_ data: Data) throws -> (package: EPUBPackage, root: URL) {
        let archive = try ZipArchive(data: data)
        let package = try EPUBPackage.parse(archive)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DomusEPUB-\(UUID().uuidString)")
        try archive.extract(to: root)
        // Resolve symlinks (/var → /private/var) so file URLs reported by WebKit compare equal.
        return (package, root.resolvingSymlinksInPath())
    }
}

extension Book {
    var hasEPUB: Bool { epubData != nil }

    /// Stores the EPUB and fills in any details the book doesn't have yet.
    func attach(_ epub: EPUBImport) {
        epubData = epub.data
        epubChapter = 0
        epubScroll = 0
        epubProgress = 0

        let package = epub.package
        if title.trimmingCharacters(in: .whitespaces).isEmpty { title = package.title }
        if authorsText.isEmpty { authorsText = package.authors.joined(separator: ", ") }
        if publisher.isEmpty { publisher = package.publisher }
        if language.isEmpty { language = package.language }
        if summary.isEmpty { summary = package.summary }
        if publishedYear == nil { publishedYear = package.year }
        if genres.isEmpty { genres = Array(package.subjects.prefix(4)) }
        if coverData == nil { coverData = epub.cover }
        if isbn.isEmpty {
            isbn = package.identifiers.lazy
                .map(BookLookupService.normalize)
                .first(where: BookLookupService.isValidISBN) ?? ""
        }
    }

    func removeEPUB() {
        epubData = nil
        epubChapter = 0
        epubScroll = 0
        epubProgress = 0
    }
}
