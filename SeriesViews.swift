import SwiftUI
import SwiftData

struct SeriesListView: View {
    @Query(sort: \Series.title) private var allSeries: [Series]
    @State private var showNew = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Series").font(Theme.serif(38))
                        Text("\(allSeries.count) series").foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Button { showNew = true } label: { Label("New Series", systemImage: "plus") }
                        .buttonStyle(PillButtonStyle())
                }

                if allSeries.isEmpty {
                    ContentUnavailableView("No series yet", systemImage: "books.vertical", description: Text("Group books into a series like “A Song of Ice and Fire”."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(allSeries) { series in
                            NavigationLink(value: series) { SeriesRow(series: series) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(40)
        }
        .sheet(isPresented: $showNew) { SeriesEditor(series: nil) }
    }
}

struct SeriesRow: View {
    let series: Series

    var body: some View {
        HStack(spacing: 18) {
            HStack(spacing: -22) {
                ForEach(Array(series.sortedBooks.prefix(3).enumerated()), id: \.element.persistentModelID) { _, book in
                    CoverView(book: book, width: 52)
                }
                if series.books.isEmpty {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.ink.opacity(0.08)).frame(width: 52, height: 78)
                }
            }
            .frame(width: 120, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                Text(series.title).font(Theme.serif(20, weight: .medium))
                Text("\(series.books.count) \(series.books.count == 1 ? "book" : "books")")
                    .font(.system(size: 12).italic())
                    .foregroundStyle(Theme.secondary)
                if !series.authorsSummary.isEmpty {
                    Text(series.authorsSummary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
            Spacer()
            let readCount = series.books.filter(\.isRead).count
            Text("\(readCount) / \(series.books.count) read")
                .font(.system(size: 12))
                .foregroundStyle(Theme.accent)
        }
        .foregroundStyle(Theme.ink)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .contentShape(Rectangle())
    }
}

struct SeriesDetailView: View {
    let series: Series
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(series.title).font(Theme.serif(38))
                    Text("\(series.books.count) books · \(series.authorsSummary)")
                        .foregroundStyle(Theme.secondary)
                }
                if series.books.isEmpty {
                    Text("No books in this series yet. Choose Edit to add some.")
                        .foregroundStyle(Theme.secondary)
                } else {
                    BookGrid(books: series.sortedBooks)
                }
            }
            .padding(40)
        }
        .navigationTitle(series.title)
        .toolbar {
            ToolbarItemGroup {
                Button { showEditor = true } label: { Label("Edit Series", systemImage: "pencil") }
                Button { confirmDelete = true } label: { Label("Delete Series", systemImage: "trash") }
            }
        }
        .sheet(isPresented: $showEditor) { SeriesEditor(series: series) }
        .confirmationDialog("Delete the series “\(series.title)”?", isPresented: $confirmDelete) {
            Button("Delete Series", role: .destructive) {
                dismiss()
                context.delete(series)
            }
        } message: {
            Text("The books stay in your library.")
        }
    }
}

/// Create or edit a series: set its title and pick which books belong to it, with their numbers.
struct SeriesEditor: View {
    let series: Series?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Book.title) private var books: [Book]

    @State private var title: String
    @State private var members: Set<PersistentIdentifier>
    @State private var numbers: [PersistentIdentifier: Double]
    @State private var filter = ""

    init(series: Series?) {
        self.series = series
        _title = State(initialValue: series?.title ?? "")
        _members = State(initialValue: Set(series?.books.map(\.persistentModelID) ?? []))
        var initial = [PersistentIdentifier: Double]()
        for book in series?.books ?? [] {
            if let number = book.seriesPosition { initial[book.persistentModelID] = number }
        }
        _numbers = State(initialValue: initial)
    }

    private var visibleBooks: [Book] {
        books.filter { filter.isEmpty || $0.title.localizedStandardContains(filter) || $0.authorsText.localizedStandardContains(filter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Series") {
                    TextField("Series title", text: $title)
                }
                Section("Books in this series (\(members.count))") {
                    TextField("Filter books", text: $filter)
                    if books.isEmpty {
                        Text("Add some books to your library first.").foregroundStyle(.secondary)
                    }
                    ForEach(visibleBooks) { book in
                        HStack {
                            Toggle(isOn: binding(for: book)) {
                                VStack(alignment: .leading) {
                                    Text(book.title)
                                    if let other = book.series, other != series {
                                        Text("Currently in “\(other.title)”").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                            if members.contains(book.persistentModelID) {
                                TextField("#", value: numberBinding(for: book), format: .number)
                                    .frame(width: 50)
                                    .multilineTextAlignment(.trailing)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(series == nil ? "Create Series" : "Save", action: save)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 520, height: 600)
    }

    private func binding(for book: Book) -> Binding<Bool> {
        let id = book.persistentModelID
        return Binding(
            get: { members.contains(id) },
            set: { isOn in
                if isOn {
                    members.insert(id)
                    if numbers[id] == nil { numbers[id] = (numbers.values.max() ?? 0).rounded(.down) + 1 }
                } else {
                    members.remove(id)
                }
            }
        )
    }

    private func numberBinding(for book: Book) -> Binding<Double?> {
        let id = book.persistentModelID
        return Binding(get: { numbers[id] }, set: { numbers[id] = $0 })
    }

    private func save() {
        let target = series ?? Series()
        if series == nil { context.insert(target) }
        target.title = title.trimmingCharacters(in: .whitespaces)

        for book in books {
            let id = book.persistentModelID
            if members.contains(id) {
                book.series = target
                book.seriesPosition = numbers[id]
            } else if book.series == target {
                book.series = nil
                book.seriesPosition = nil
            }
        }
        dismiss()
    }
}
