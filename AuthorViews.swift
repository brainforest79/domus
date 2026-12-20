import SwiftUI
import SwiftData

/// Navigation value for an author's page. Authors are identified by name, matching how books store them.
struct AuthorRoute: Hashable {
    let name: String
}

/// Every author in the library, with their photo and how many books they have.
struct AuthorsView: View {
    @Query(sort: \Book.title) private var books: [Book]
    @Query private var authors: [Author]

    private struct Entry: Identifiable {
        let name: String
        let count: Int
        var id: String { name.lowercased() }
    }

    /// Distinct author names (case-insensitive) across all books, sorted alphabetically.
    private var entries: [Entry] {
        var counts: [String: (name: String, count: Int)] = [:]
        for book in books {
            for name in book.authorList {
                let key = name.lowercased()
                counts[key, default: (name, 0)].count += 1
            }
        }
        return counts.values
            .map { Entry(name: $0.name, count: $0.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func author(named name: String) -> Author? {
        authors.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Authors").font(Theme.serif(38))
                    Text("\(entries.count) authors").foregroundStyle(Theme.secondary)
                }

                if entries.isEmpty {
                    ContentUnavailableView("No authors yet", systemImage: "person.2", description: Text("Authors appear here once you add books."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 320), spacing: 16)], spacing: 16) {
                        ForEach(entries) { entry in
                            NavigationLink(value: AuthorRoute(name: entry.name)) {
                                row(entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(40)
        }
    }

    private func row(_ entry: Entry) -> some View {
        HStack(spacing: 14) {
            AuthorPhoto(data: author(named: entry.name)?.photoData, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(entry.count == 1 ? "1 book" : "\(entry.count) books")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .foregroundStyle(Theme.ink)
        .contentShape(Rectangle())
    }
}

/// An author's page: photo, bio and all their books in the library.
struct AuthorDetailView: View {
    let name: String
    @Query(sort: \Book.title) private var books: [Book]
    @Query private var authors: [Author]
    @Environment(\.modelContext) private var context
    @State private var isRefreshing = false

    private var author: Author? {
        authors.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private var authorBooks: [Book] {
        books.filter { book in
            book.authorList.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    /// One group of the author's books: a series in reading order, or the books outside any series.
    private struct Shelf: Identifiable {
        let id: String
        let title: String
        let books: [Book]
    }

    /// Books grouped per series (alphabetical), each in series order so book 1 comes first;
    /// books that belong to no series come last.
    private var shelves: [Shelf] {
        let inSeries = authorBooks.filter { $0.series != nil }
        let standalone = authorBooks.filter { $0.series == nil }

        var groups: [String: [Book]] = [:]
        var titles: [String: String] = [:]
        for book in inSeries {
            guard let series = book.series else { continue }
            let key = series.title.lowercased()
            groups[key, default: []].append(book)
            titles[key] = series.title
        }

        var result: [Shelf] = groups.keys
            .sorted { (titles[$0] ?? "").localizedStandardCompare(titles[$1] ?? "") == .orderedAscending }
            .map { key in
                Shelf(id: key, title: titles[key] ?? key, books: (groups[key] ?? []).sorted(by: Self.seriesOrder))
            }
        if !standalone.isEmpty {
            let title = result.isEmpty ? "Books" : "Standalone"
            result.append(Shelf(id: "\u{0}standalone", title: title, books: standalone))
        }
        return result
    }

    private static func seriesOrder(_ a: Book, _ b: Book) -> Bool {
        switch (a.seriesPosition, b.seriesPosition) {
        case let (x?, y?): x != y ? x < y : a.title < b.title
        case (_?, nil): true
        case (nil, _?): false
        case (nil, nil): a.title < b.title
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                HStack(alignment: .top, spacing: 32) {
                    AuthorPhoto(data: author?.photoData, size: 140)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(name).font(Theme.serif(40))
                        if let tagline = author?.tagline, !tagline.isEmpty {
                            Text(tagline).font(.system(size: 13).italic()).foregroundStyle(Theme.secondary)
                        }
                        if let bio = author?.bio, !bio.isEmpty {
                            Text(bio).font(.system(size: 13)).lineSpacing(4).foregroundStyle(Theme.ink.opacity(0.85))
                        } else if isRefreshing || author?.fetchedAt == nil {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Looking up author…").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                            }
                        } else {
                            Text("No online details found for this author.")
                                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        }
                        HStack(spacing: 12) {
                            if let author, let url = URL(string: author.sourceURLString), !author.sourceName.isEmpty {
                                Link("Source: \(author.sourceName)", destination: url).font(.system(size: 12))
                            }
                            Button("Refresh") { refresh() }
                                .buttonStyle(.link)
                                .font(.system(size: 12))
                                .disabled(isRefreshing)
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: 30) {
                    Text(authorBooks.count == 1 ? "1 book" : "\(authorBooks.count) books").font(Theme.serif(22))
                    ForEach(shelves) { shelf in
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(shelf.title).font(Theme.serif(18, weight: .semibold))
                                Text(shelf.books.count == 1 ? "1 book" : "\(shelf.books.count) books")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.secondary)
                            }
                            BookGrid(books: shelf.books)
                        }
                    }
                }
            }
            .padding(40)
        }
        .navigationTitle(name)
        .task {
            // Make sure there's a record, and look the author up if that never happened.
            let record: Author
            if let author { record = author } else {
                record = Author(name: name)
                context.insert(record)
            }
            if record.fetchedAt == nil { await refreshAuthor(record) }
        }
    }

    private func refresh() {
        guard let author else { return }
        Task { await refreshAuthor(author) }
    }

    private func refreshAuthor(_ author: Author) async {
        isRefreshing = true
        await AuthorStore.refresh(author, bookTitle: authorBooks.first?.title ?? "")
        isRefreshing = false
    }
}

/// Round author photo with a placeholder silhouette.
struct AuthorPhoto: View {
    let data: Data?
    var size: CGFloat

    var body: some View {
        if let data, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: size * 0.4))
                .foregroundStyle(Theme.secondary)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.ink.opacity(0.06)))
        }
    }
}
