import SwiftUI
import SwiftData

struct SmartCollectionsView: View {
    @Query(sort: \SmartCollection.name) private var collections: [SmartCollection]
    @Query private var books: [Book]
    @Environment(\.modelContext) private var context
    /// Set once the built-in collections have been created, so deleting them sticks.
    @AppStorage("didSeedDefaultSmartCollections") private var didSeedDefaults = false
    @State private var showNew = false

    /// Creates the built-in "no genre" and "no cover" collections the first time.
    private func seedDefaultsIfNeeded() {
        guard !didSeedDefaults else { return }
        didSeedDefaults = true
        guard collections.isEmpty || !collections.contains(where: { $0.name == "Books with no genre" }) else { return }
        let noGenre = SmartCollection(name: "Books with no genre")
        noGenre.onlyWithoutGenre = true
        let noCover = SmartCollection(name: "Books with no cover")
        noCover.onlyWithoutCover = true
        context.insert(noGenre)
        context.insert(noCover)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Collections").font(Theme.serif(38))
                        Text("\(collections.count) smart \(collections.count == 1 ? "collection" : "collections")")
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Button { showNew = true } label: { Label("New Smart Collection", systemImage: "plus") }
                        .buttonStyle(PillButtonStyle())
                }

                if collections.isEmpty {
                    ContentUnavailableView("No smart collections yet", systemImage: "sparkles.rectangle.stack",
                                           description: Text("Collect books automatically by author, genre or publication year."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(collections) { collection in
                            NavigationLink(value: collection) {
                                row(collection)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(40)
        }
        .sheet(isPresented: $showNew) { SmartCollectionEditor(collection: nil) }
        .task { seedDefaultsIfNeeded() }
    }

    private func row(_ collection: SmartCollection) -> some View {
        let matching = books.filter(collection.includes)
        return HStack(spacing: 18) {
            HStack(spacing: -22) {
                ForEach(Array(matching.prefix(3)), id: \.persistentModelID) { book in
                    CoverView(book: book, width: 52)
                }
                if matching.isEmpty {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.ink.opacity(0.08)).frame(width: 52, height: 78)
                }
            }
            .frame(width: 120, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                Text(collection.name).font(Theme.serif(20, weight: .medium))
                Text("\(matching.count) \(matching.count == 1 ? "book" : "books")")
                    .font(.system(size: 12).italic())
                    .foregroundStyle(Theme.secondary)
                Text(collection.ruleSummary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
        }
        .foregroundStyle(Theme.ink)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .contentShape(Rectangle())
    }
}

struct SmartCollectionDetailView: View {
    let collection: SmartCollection
    @Query(sort: \Book.title) private var books: [Book]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var confirmDelete = false

    var body: some View {
        let matching = books.filter(collection.includes)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(collection.name).font(Theme.serif(38))
                    Text("\(matching.count) books · \(collection.ruleSummary)")
                        .foregroundStyle(Theme.secondary)
                }
                if matching.isEmpty {
                    Text("No books match these rules yet.").foregroundStyle(Theme.secondary)
                } else {
                    BookGrid(books: matching)
                }
            }
            .padding(40)
        }
        .navigationTitle(collection.name)
        .toolbar {
            ToolbarItemGroup {
                Button { showEditor = true } label: { Label("Edit Collection", systemImage: "pencil") }
                Button { confirmDelete = true } label: { Label("Delete Collection", systemImage: "trash") }
            }
        }
        .sheet(isPresented: $showEditor) { SmartCollectionEditor(collection: collection) }
        .confirmationDialog("Delete the collection “\(collection.name)”?", isPresented: $confirmDelete) {
            Button("Delete Collection", role: .destructive) {
                dismiss()
                context.delete(collection)
            }
        } message: {
            Text("The books stay in your library.")
        }
    }
}

/// Create or edit a smart collection: name plus author, genre and year rules.
struct SmartCollectionEditor: View {
    let collection: SmartCollection?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var books: [Book]

    @State private var name: String
    @State private var authors: [String]
    @State private var genres: [String]
    @State private var requiresAllGenres: Bool
    @State private var onlyWithoutGenre: Bool
    @State private var onlyWithoutCover: Bool
    @State private var useFrom: Bool
    @State private var useTo: Bool
    @State private var yearFrom: Int
    @State private var yearTo: Int

    init(collection: SmartCollection?) {
        self.collection = collection
        let thisYear = Calendar.current.component(.year, from: .now)
        _name = State(initialValue: collection?.name ?? "")
        _authors = State(initialValue: collection?.authors ?? [])
        _genres = State(initialValue: collection?.genres ?? [])
        _requiresAllGenres = State(initialValue: collection?.requiresAllGenres ?? false)
        _onlyWithoutGenre = State(initialValue: collection?.onlyWithoutGenre ?? false)
        _onlyWithoutCover = State(initialValue: collection?.onlyWithoutCover ?? false)
        _useFrom = State(initialValue: collection?.yearFrom != nil)
        _useTo = State(initialValue: collection?.yearTo != nil)
        _yearFrom = State(initialValue: collection?.yearFrom ?? 2000)
        _yearTo = State(initialValue: collection?.yearTo ?? thisYear)
    }

    private var allAuthors: [String] {
        Array(Set(books.flatMap(\.authorList))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var allGenres: [String] {
        Array(Set(books.flatMap(\.genres))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// A throwaway collection holding the current rules, used for the live match count.
    private var draft: SmartCollection {
        let draft = SmartCollection(name: name)
        apply(to: draft)
        return draft
    }

    var body: some View {
        let matchCount = books.filter(draft.includes).count
        VStack(spacing: 0) {
            Form {
                Section("Name") {
                    TextField("Collection name", text: $name, prompt: Text("Collection name"))
                        .labelsHidden()
                        .formField()
                }
                Section("Authors") {
                    picker(title: "Add author", options: allAuthors, selection: $authors)
                }
                Section("Genres") {
                    Toggle("No genre", isOn: $onlyWithoutGenre)
                    if !onlyWithoutGenre {
                        picker(title: "Add genre", options: allGenres, selection: $genres)
                    }
                    if !onlyWithoutGenre && genres.count > 1 {
                        Picker("Match", selection: $requiresAllGenres) {
                            Text("Any of these genres").tag(false)
                            Text("All of these genres").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section("Cover") {
                    Toggle("No cover", isOn: $onlyWithoutCover)
                }
                Section("Publication year") {
                    Toggle("From", isOn: $useFrom)
                    if useFrom {
                        TextField("Year", value: $yearFrom, format: .number.grouping(.never))
                            .multilineTextAlignment(.trailing)
                            .formField()
                    }
                    Toggle("Until", isOn: $useTo)
                    if useTo {
                        TextField("Year", value: $yearTo, format: .number.grouping(.never))
                            .multilineTextAlignment(.trailing)
                            .formField()
                    }
                }
                Section {
                    Text("\(matchCount) \(matchCount == 1 ? "book matches" : "books match") right now")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(collection == nil ? "Create Collection" : "Save", action: save)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .frame(width: 520, height: 640)
    }

    /// Chips for the chosen values plus a menu to add more from the library.
    private func picker(title: String, options: [String], selection: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !selection.wrappedValue.isEmpty {
                FlowLayout {
                    ForEach(selection.wrappedValue, id: \.self) { value in
                        GenreChip(text: value) { selection.wrappedValue.removeAll { $0 == value } }
                    }
                }
            }
            let remaining = options.filter { !selection.wrappedValue.contains($0) }
            Menu(title) {
                ForEach(remaining, id: \.self) { option in
                    Button(option) { selection.wrappedValue.append(option) }
                }
            }
            .disabled(remaining.isEmpty)
            .fixedSize()
        }
    }

    private func apply(to target: SmartCollection) {
        target.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        target.authors = authors
        target.genres = onlyWithoutGenre ? [] : genres
        target.onlyWithoutGenre = onlyWithoutGenre
        target.onlyWithoutCover = onlyWithoutCover
        target.requiresAllGenres = requiresAllGenres
        target.yearFrom = useFrom ? yearFrom : nil
        target.yearTo = useTo ? yearTo : nil
    }

    private func save() {
        let target = collection ?? SmartCollection()
        if collection == nil { context.insert(target) }
        apply(to: target)
        dismiss()
    }
}
