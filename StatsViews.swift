import SwiftUI
import SwiftData
import Charts

private struct RankedItem: Identifiable {
    let name: String
    let count: Int
    var id: String { name }
}

/// Dashboard with reading and library statistics.
struct StatsView: View {
    @Query private var allBooks: [Book]
    @Query private var allSeries: [Series]

    /// Owned books only; wishlist books don't count towards the stats.
    private var books: [Book] { allBooks.filter { !$0.isWishlist } }

    private var calendar: Calendar { .current }

    private var readBooks: [Book] { books.filter(\.isRead) }
    private var ratedBooks: [Book] { books.filter { $0.rating > 0 } }

    private var pagesRead: Int { readBooks.compactMap(\.pageCount).reduce(0, +) }

    private var averageRating: Double? {
        ratedBooks.isEmpty ? nil : Double(ratedBooks.map(\.rating).reduce(0, +)) / Double(ratedBooks.count)
    }

    private var booksReadThisYear: Int {
        let year = calendar.component(.year, from: .now)
        return readBooks.filter { $0.dateRead.map { calendar.component(.year, from: $0) == year } ?? false }.count
    }

    private var authorCount: Int { Set(books.flatMap(\.authorList)).count }

    /// Books finished in each of the last 12 months, oldest first.
    private var monthlyReads: [(month: Date, count: Int)] {
        guard let thisMonth = calendar.dateInterval(of: .month, for: .now)?.start else { return [] }
        return (0..<12).reversed().compactMap { offset in
            guard let start = calendar.date(byAdding: .month, value: -offset, to: thisMonth),
                  let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
            let count = readBooks.filter { ($0.dateRead ?? .distantPast) >= start && ($0.dateRead ?? .distantPast) < end }.count
            return (start, count)
        }
    }

    private var topGenres: [RankedItem] { Self.ranked(books.flatMap(\.genres)) }

    private var topAuthors: [RankedItem] { Self.ranked(books.flatMap(\.authorList)) }

    /// Counts occurrences of each name and returns the 8 most frequent, ties broken alphabetically.
    private static func ranked(_ names: [String]) -> [RankedItem] {
        var counts: [String: Int] = [:]
        for name in names { counts[name, default: 0] += 1 }
        var items: [RankedItem] = counts.map { RankedItem(name: $0.key, count: $0.value) }
        items.sort { (a: RankedItem, b: RankedItem) -> Bool in
            if a.count != b.count { return a.count > b.count }
            return a.name < b.name
        }
        return Array(items.prefix(8))
    }

    private var ratingCounts: [(stars: Int, count: Int)] {
        (1...5).map { stars in (stars, ratedBooks.filter { $0.rating == stars }.count) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Text("Stats").font(Theme.serif(32))

                if books.isEmpty {
                    ContentUnavailableView("No books yet", systemImage: "chart.bar", description: Text("Add some books to see your stats."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16)], spacing: 16) {
                        StatTile(value: "\(books.count)", label: "Books in library", symbol: "books.vertical")
                        StatTile(value: "\(readBooks.count)", label: "Books read", symbol: "checkmark.circle")
                        StatTile(value: "\(booksReadThisYear)", label: "Read this year", symbol: "calendar")
                        StatTile(value: "\(books.filter(\.isReading).count)", label: "Reading now", symbol: "book")
                        StatTile(value: "\(books.filter(\.isDNF).count)", label: "Did not finish", symbol: "xmark.circle")
                        StatTile(value: pagesRead.formatted(), label: "Pages read", symbol: "doc.text")
                        StatTile(value: averageRating.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–",
                                 label: "Average rating", symbol: "star")
                        StatTile(value: "\(allSeries.count)", label: "Series", symbol: "square.stack")
                        StatTile(value: "\(authorCount)", label: "Authors", symbol: "person.2")
                        StatTile(value: "\(books.filter(\.isOnLoan).count)", label: "On loan", symbol: "arrow.left.arrow.right")
                        StatTile(value: "\(allBooks.count - books.count)", label: "On wishlist", symbol: "heart")
                    }

                    StatCard(title: "Books read, last 12 months") {
                        Chart(monthlyReads, id: \.month) { item in
                            BarMark(x: .value("Month", item.month, unit: .month), y: .value("Books", item.count))
                                .foregroundStyle(Theme.accent)
                                .cornerRadius(4)
                        }
                        // Light horizontal guides only; no vertical grid or axis line.
                        .chartYAxis {
                            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                                AxisGridLine().foregroundStyle(Theme.ink.opacity(0.06))
                                AxisValueLabel().foregroundStyle(Theme.secondary)
                            }
                        }
                        .chartXAxis {
                            AxisMarks(values: .stride(by: .month)) { _ in
                                AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                                    .foregroundStyle(Theme.secondary)
                            }
                        }
                        .frame(height: 200)
                    }

                    HStack(alignment: .top, spacing: 16) {
                        StatCard(title: "Top genres") {
                            rankedChart(topGenres, emptyText: "No genres set yet.")
                        }
                        StatCard(title: "Top authors") {
                            rankedChart(topAuthors, emptyText: "No authors yet.")
                        }
                    }

                    StatCard(title: "Ratings") {
                        if ratedBooks.isEmpty {
                            Text("No rated books yet.").foregroundStyle(Theme.secondary)
                        } else {
                            let counts = ratingCounts
                            let maxCount = max(counts.map(\.count).max() ?? 1, 1)
                            VStack(spacing: 12) {
                                ForEach(counts.reversed(), id: \.stars) { item in
                                    BarRow(label: String(repeating: "★", count: item.stars),
                                           count: item.count,
                                           fraction: Double(item.count) / Double(maxCount),
                                           tint: Color(red: 0.93, green: 0.69, blue: 0.20),
                                           labelWidth: 70)
                                }
                            }
                        }
                    }
                }
            }
            .padding(40)
        }
    }

    @ViewBuilder
    private func rankedChart(_ items: [RankedItem], emptyText: String) -> some View {
        if items.isEmpty {
            Text(emptyText).foregroundStyle(Theme.secondary)
        } else {
            let maxCount = max(items.map(\.count).max() ?? 1, 1)
            VStack(spacing: 12) {
                ForEach(items) { item in
                    BarRow(label: item.name, count: item.count, fraction: Double(item.count) / Double(maxCount))
                }
            }
        }
    }
}

/// One horizontal bar: name on the left, proportional capsule, count on the right.
private struct BarRow: View {
    let label: String
    let count: Int
    let fraction: Double
    var tint: Color = Theme.accent
    var labelWidth: CGFloat = 130

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: labelWidth, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ink.opacity(0.06))
                    Capsule()
                        .fill(tint)
                        .frame(width: count == 0 ? 0 : max(geo.size.width * fraction, 10))
                }
            }
            .frame(height: 10)
            Text("\(count)")
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.accent.opacity(0.12)))
            Text(value)
                .font(Theme.serif(32, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.ink.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }
}

private struct StatCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(Theme.serif(20))
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.ink.opacity(0.08)))
    }
}
