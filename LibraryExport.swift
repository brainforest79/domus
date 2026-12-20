import SwiftUI
import AppKit
import CoreText
import UniformTypeIdentifiers

/// A value-type snapshot of a book used for exporting/sharing.
nonisolated struct BookRow: Sendable {
    var title: String
    var authors: String
    var series: String
    var isbn: String
    var status: String
    var loan: String

    @MainActor
    init(_ book: Book) {
        title = book.title
        authors = book.authorsText
        series = book.seriesLabel ?? ""
        isbn = book.isbn
        status = book.isRead ? "Read" : (book.isReading ? "Reading" : (book.isDNF ? "DNF" : "Unread"))
        switch book.loanStatus {
        case .none: loan = ""
        case .lentOut: loan = "Lent to \(book.loanFriend)"
        case .borrowed: loan = "Borrowed from \(book.loanFriend)"
        }
    }
}

nonisolated enum LibraryExporter {
    static func text(_ rows: [BookRow]) -> String {
        let lines = rows.map { row -> String in
            var line = row.title
            if !row.authors.isEmpty { line += " — \(row.authors)" }
            var extras = [String]()
            if !row.series.isEmpty { extras.append(row.series) }
            extras.append(row.status)
            if !row.loan.isEmpty { extras.append(row.loan) }
            return "• \(line) (\(extras.joined(separator: ", ")))"
        }
        return "My Library (\(rows.count) books)\n\n" + lines.joined(separator: "\n")
    }

    static func csv(_ rows: [BookRow]) -> String {
        func field(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let header = "Title,Authors,Series,ISBN,Status,Loan"
        let body = rows.map { [$0.title, $0.authors, $0.series, $0.isbn, $0.status, $0.loan].map(field).joined(separator: ",") }
        return ([header] + body).joined(separator: "\n")
    }

    static func pdf(_ rows: [BookRow]) -> Data {
        let text = NSMutableAttributedString()
        text.append(NSAttributedString(string: "My Library\n\n", attributes: [.font: NSFont.systemFont(ofSize: 22, weight: .bold)]))
        for row in rows {
            text.append(NSAttributedString(string: row.title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]))
            var detail = row.authors.isEmpty ? "" : " — \(row.authors)"
            if !row.series.isEmpty { detail += "  [\(row.series)]" }
            detail += "  · \(row.status)"
            if !row.loan.isEmpty { detail += " · \(row.loan)" }
            text.append(NSAttributedString(string: detail + "\n\n", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        }

        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }

        let framesetter = CTFramesetterCreateWithAttributedString(text)
        var location = 0
        repeat {
            context.beginPDFPage(nil)
            let path = CGPath(rect: box.insetBy(dx: 54, dy: 54), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
            let visible = CTFrameGetVisibleStringRange(frame).length
            if visible == 0 { break }
            location += visible
        } while location < text.length
        context.closePDF()
        return data as Data
    }
}

nonisolated struct LibraryCSV: Transferable {
    let rows: [BookRow]

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { item in
            let url = FileManager.default.temporaryDirectory.appending(path: "My Library.csv")
            try Data(LibraryExporter.csv(item.rows).utf8).write(to: url)
            return SentTransferredFile(url)
        }
    }
}

nonisolated struct LibraryPDF: Transferable {
    let rows: [BookRow]

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { item in
            let url = FileManager.default.temporaryDirectory.appending(path: "My Library.pdf")
            try LibraryExporter.pdf(item.rows).write(to: url)
            return SentTransferredFile(url)
        }
    }
}
