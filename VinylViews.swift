import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

// MARK: - Shared pieces

/// Square record sleeve; falls back to a generated sleeve when no image is set.
struct VinylCoverView: View {
    let record: VinylRecord
    var width: CGFloat = 160

    var body: some View {
        Group {
            if let data = record.coverData, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: width, height: width)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .saturation(record.isWishlist ? 0.25 : 1)
        .opacity(record.isWishlist ? 0.6 : 1)
        .overlay {
            if record.isWishlist {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Theme.ink.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            }
        }
        .shadow(color: .black.opacity(record.isWishlist ? 0 : 0.25), radius: width / 16, x: 0, y: width / 22)
    }

    private var placeholder: some View {
        let hue = Double(abs(record.title.hashValue) % 360) / 360
        return ZStack {
            Color(hue: hue, saturation: 0.35, brightness: 0.45)
            VStack(spacing: 6) {
                Image(systemName: "opticaldisc").font(.system(size: width / 5)).opacity(0.7)
                Text(record.title.isEmpty ? "Untitled" : record.title)
                    .font(Theme.serif(width / 10, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if !record.artist.isEmpty {
                    Text(record.artist).font(.system(size: width / 13)).opacity(0.8).lineLimit(2)
                }
            }
            .foregroundStyle(.white)
            .padding(width / 10)
        }
    }
}

/// Grid of record sleeves with title and artist underneath.
struct VinylGrid: View {
    let records: [VinylRecord]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 200), spacing: 24, alignment: .top)], alignment: .leading, spacing: 28) {
            ForEach(records) { record in
                NavigationLink(value: record) {
                    VStack(alignment: .leading, spacing: 8) {
                        VinylCoverView(record: record, width: 160)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.title.isEmpty ? "Untitled" : record.title)
                                .font(.system(size: 13, weight: .semibold)).lineLimit(2)
                            if !record.artist.isEmpty {
                                Text(record.artist).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                            }
                        }
                        .frame(width: 160, alignment: .leading)
                    }
                    .foregroundStyle(Theme.ink)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private func sortedUnique(_ values: [String]) -> [String] {
    Array(Set(values.filter { !$0.isEmpty })).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

// MARK: - My Vinyl Collection

private enum VinylSort: String, CaseIterable, Identifiable {
    case title = "Title", artist = "Artist", year = "Year", added = "Recently Added"
    var id: String { rawValue }
}

private enum VinylFilter: String, CaseIterable, Identifiable {
    case owned = "Collection", wishlist = "Wishlist", all = "All"
    var id: String { rawValue }
}

struct VinylCollectionView: View {
    var onAdd: () -> Void = {}
    @Query private var records: [VinylRecord]
    @State private var sort: VinylSort = .artist
    @State private var filter: VinylFilter = .owned
    @State private var genre: String?

    private var shown: [VinylRecord] {
        var list = records.filter {
            switch filter {
            case .owned: !$0.isWishlist
            case .wishlist: $0.isWishlist
            case .all: true
            }
        }
        if let genre { list = list.filter { $0.genres.contains { $0.caseInsensitiveCompare(genre) == .orderedSame } } }
        switch sort {
        case .title: return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return list.sorted {
                let order = $0.artist.localizedStandardCompare($1.artist)
                return order == .orderedSame ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : order == .orderedAscending
            }
        case .year: return list.sorted { ($0.year ?? .max) < ($1.year ?? .max) }
        case .added: return list.sorted { $0.dateAdded > $1.dateAdded }
        }
    }

    var body: some View {
        let genres = sortedUnique(records.flatMap(\.genres))
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("My Vinyl Collection").font(Theme.serif(38))
                        Text("\(shown.count) \(shown.count == 1 ? "record" : "records")").foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Picker("Show", selection: $filter) {
                        ForEach(VinylFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                    Menu {
                        Picker("Sort by", selection: $sort) {
                            ForEach(VinylSort.allCases) { Text($0.rawValue).tag($0) }
                        }
                    } label: { Label("Sort: \(sort.rawValue)", systemImage: "arrow.up.arrow.down") }
                    .fixedSize()
                }

                if !genres.isEmpty {
                    FlowLayout(spacing: 8) {
                        ForEach(genres, id: \.self) { name in
                            let selected = genre?.caseInsensitiveCompare(name) == .orderedSame
                            Button { genre = selected ? nil : name } label: { GenreChip(text: name, isSelected: selected) }
                                .buttonStyle(.plain)
                        }
                    }
                }

                if shown.isEmpty {
                    ContentUnavailableView {
                        Label(records.isEmpty ? "No records yet" : "Nothing to show", systemImage: "opticaldisc")
                    } description: {
                        Text(records.isEmpty ? "Add your first vinyl record." : "No records match this filter.")
                    } actions: {
                        if records.isEmpty { Button("Add Record", action: onAdd).buttonStyle(PillButtonStyle()) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    VinylGrid(records: shown)
                }
            }
            .padding(40)
        }
    }
}

struct VinylSearchResultsView: View {
    let query: String
    let records: [VinylRecord]

    var body: some View {
        let matching = records.filter { $0.matches(query) }
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Text("Results for “\(query)”").font(Theme.serif(32))
                if matching.isEmpty {
                    ContentUnavailableView.search(text: query).frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    VinylGrid(records: matching)
                }
            }
            .padding(40)
        }
    }
}

// MARK: - Detail

struct VinylDetailView: View {
    let record: VinylRecord
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var showLoan = false
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 40) {
                VinylCoverView(record: record, width: 280)
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.title.isEmpty ? "Untitled" : record.title).font(Theme.serif(36))
                        if !record.artist.isEmpty { Text(record.artist).font(Theme.serif(20)).foregroundStyle(Theme.secondary) }
                        if record.isWishlist { Text("On your wishlist").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent) }
                    }
                    if !record.genres.isEmpty {
                        FlowLayout(spacing: 8) { ForEach(record.genres, id: \.self) { GenreChip(text: $0) } }
                    }
                    details
                    if !record.tracks.isEmpty { tracklist }
                    if !record.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("NOTES").font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(Theme.secondary)
                            Text(record.notes)
                        }
                    }
                    HStack(spacing: 10) {
                        if record.isWishlist {
                            Button("I Got It") { record.markOwned() }.buttonStyle(PillButtonStyle())
                        } else {
                            Button { showLoan = true } label: {
                                Label(record.isOnLoan ? "On Loan…" : "Loan…", systemImage: "arrow.left.arrow.right")
                            }
                            .buttonStyle(PillButtonStyle(filled: false))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(40)
        }
        .navigationTitle(record.title)
        .toolbar {
            ToolbarItemGroup {
                Button { showEditor = true } label: { Label("Edit Record", systemImage: "pencil") }
                Button { confirmDelete = true } label: { Label("Delete Record", systemImage: "trash") }
            }
        }
        .sheet(isPresented: $showEditor) { VinylEditor(record: record) }
        .sheet(isPresented: $showLoan) { VinylLoanSheet(record: record) }
        .confirmationDialog("Delete “\(record.title)”?", isPresented: $confirmDelete) {
            Button("Delete Record", role: .destructive) {
                dismiss()
                context.delete(record)
            }
        } message: {
            Text("This can't be undone.")
        }
    }

    /// Tracks grouped by side, with the total playing time when every length is known.
    private var tracklist: some View {
        let sides = record.tracks.reduce(into: [(side: String, tracks: [VinylTrack])]()) { groups, track in
            if let last = groups.indices.last, groups[last].side == track.side {
                groups[last].tracks.append(track)
            } else {
                groups.append((track.side, [track]))
            }
        }
        let total = record.tracks.compactMap(\.durationSeconds).reduce(0, +)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TRACKS").font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(Theme.secondary)
                if total > 0 {
                    Text(Duration.seconds(total).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            ForEach(Array(sides.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 4) {
                    if !group.side.isEmpty && sides.count > 1 {
                        Text("Side \(group.side)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                    }
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
                        ForEach(group.tracks) { track in
                            GridRow {
                                Text(track.position).foregroundStyle(Theme.secondary).monospacedDigit()
                                Text(track.title)
                                Text(track.durationText).foregroundStyle(Theme.secondary).monospacedDigit()
                                    .gridColumnAlignment(.trailing)
                            }
                        }
                    }
                    .font(.system(size: 14))
                }
            }
        }
    }

    private var details: some View {
        let rows: [(String, String)] = [
            ("Label", record.label),
            ("Year", record.year.map { $0.formatted(.number.grouping(.never)) } ?? ""),
            ("Format", record.formatSummary),
            ("Pressing", record.pressing),
            ("Catalog no.", record.catalogNumber),
            ("Barcode", record.barcode),
            ("Discogs", record.discogsID.map { "r\($0)" } ?? ""),
            ("Media condition", record.mediaGrade.isEmpty ? "" : "\(record.mediaGrade) · \(VinylGrade.name(for: record.mediaGrade))"),
            ("Sleeve condition", record.sleeveGrade.isEmpty ? "" : "\(record.sleeveGrade) · \(VinylGrade.name(for: record.sleeveGrade))"),
            ("Price paid", record.pricePaid.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? ""),
            ("Acquired", record.dateAcquired?.formatted(date: .long, time: .omitted) ?? ""),
            ("Loan", loanText)
        ].filter { !$0.1.isEmpty }
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 8) {
            ForEach(rows, id: \.0) { row in
                GridRow {
                    Text(row.0).foregroundStyle(Theme.secondary)
                    Text(row.1)
                }
            }
        }
        .font(.system(size: 14))
    }

    private var loanText: String {
        guard record.isOnLoan else { return "" }
        let who = record.loanFriend.isEmpty ? "a friend" : record.loanFriend
        let since = record.loanDate.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return "\(record.loanStatus.friendPrompt) \(who)\(since)"
    }
}

struct VinylLoanSheet: View {
    let record: VinylRecord
    @Environment(\.dismiss) private var dismiss
    @State private var status: LoanStatus
    @State private var friend: String
    @State private var date: Date

    init(record: VinylRecord) {
        self.record = record
        _status = State(initialValue: record.loanStatus)
        _friend = State(initialValue: record.loanFriend)
        _date = State(initialValue: record.loanDate ?? .now)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Status", selection: $status) {
                    ForEach(LoanStatus.allCases) { Text($0.label).tag($0) }
                }
                if status != .none {
                    TextField(status.friendPrompt, text: $friend, prompt: Text("Name")).formField()
                    DatePicker("Since", selection: $date, displayedComponents: .date)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if status == .none {
                        record.returnLoan()
                    } else {
                        record.loanStatus = status
                        record.loanFriend = friend.trimmingCharacters(in: .whitespacesAndNewlines)
                        record.loanDate = date
                    }
                    dismiss()
                }
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 420, height: 300)
    }
}

// MARK: - Editor

struct VinylEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var allRecords: [VinylRecord]

    let record: VinylRecord?
    private let onSaved: ((VinylRecord) -> Void)?

    @State private var title = ""
    @State private var artist = ""
    @State private var label = ""
    @State private var year: Int?
    @State private var genres: [String] = []
    @State private var newGenre = ""
    @State private var sizeInches: Int?
    @State private var speedRPM: Int?
    @State private var discCount = 1
    @State private var pressing = ""
    @State private var catalogNumber = ""
    @State private var barcode = ""
    @State private var mediaGrade = ""
    @State private var sleeveGrade = ""
    @State private var pricePaid: Double?
    @State private var hasDateAcquired = false
    @State private var dateAcquired = Date.now
    @State private var notes = ""
    @State private var coverData: Data?
    @State private var isWishlist = false
    @State private var statusMessage: String?
    @State private var showImporter = false
    @State private var showLookup = false
    @State private var tracks: [VinylTrack] = []
    /// Shown the way Discogs prints it, e.g. "r23966828".
    @State private var discogsID = ""

    /// True when the editor was opened from a barcode scan, so the lookup should start by itself.
    private let startsWithLookup: Bool

    init(record: VinylRecord? = nil, wishlist: Bool = false, scannedBarcode: String? = nil, onSaved: ((VinylRecord) -> Void)? = nil) {
        self.record = record
        self.onSaved = onSaved
        startsWithLookup = scannedBarcode != nil
        if let scannedBarcode { _barcode = State(initialValue: scannedBarcode) }
        _isWishlist = State(initialValue: record?.isWishlist ?? wishlist)
        if let record {
            _title = State(initialValue: record.title)
            _artist = State(initialValue: record.artist)
            _label = State(initialValue: record.label)
            _year = State(initialValue: record.year)
            _genres = State(initialValue: record.genres)
            _sizeInches = State(initialValue: record.sizeInches)
            _speedRPM = State(initialValue: record.speedRPM)
            _discCount = State(initialValue: record.discCount)
            _pressing = State(initialValue: record.pressing)
            _catalogNumber = State(initialValue: record.catalogNumber)
            _barcode = State(initialValue: record.barcode)
            _mediaGrade = State(initialValue: record.mediaGrade)
            _sleeveGrade = State(initialValue: record.sleeveGrade)
            _pricePaid = State(initialValue: record.pricePaid)
            _hasDateAcquired = State(initialValue: record.dateAcquired != nil)
            _dateAcquired = State(initialValue: record.dateAcquired ?? .now)
            _notes = State(initialValue: record.notes)
            _coverData = State(initialValue: record.coverData)
            _tracks = State(initialValue: record.tracks)
            _discogsID = State(initialValue: record.discogsID.map { "r\($0)" } ?? "")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 28) {
                coverColumn
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        recordSection
                        formatSection
                        genresSection
                        tracksSection
                        purchaseSection
                        notesSection
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 4)
                }
            }
            .padding(24)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(record == nil ? (isWishlist ? "Add to Wishlist" : "Add Record") : "Save", action: save)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .frame(width: 900, height: 640)
        .task {
            // A short pause lets this sheet finish appearing before the lookup sheet opens on top of it.
            guard startsWithLookup else { return }
            try? await Task.sleep(for: .milliseconds(400))
            showLookup = true
        }
        .sheet(isPresented: $showLookup) {
            VinylCandidatesSheet(query: lookupQuery, onSelect: applyLookup)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), let normalized = ImageTools.normalized(data) {
                coverData = normalized
                statusMessage = nil
            } else {
                statusMessage = "That file couldn't be read as an image."
            }
        }
    }

    // MARK: Sections

    private var previewRecord: VinylRecord {
        let preview = VinylRecord(title: title)
        preview.artist = artist
        preview.coverData = coverData
        return preview
    }

    private var coverColumn: some View {
        VStack(spacing: 14) {
            VinylCoverView(record: previewRecord, width: 150)
            VStack(spacing: 8) {
                Button("Choose Image…") { showImporter = true }
                Button("Paste Image") { pasteImage() }
                Button("Remove Cover", role: .destructive) { coverData = nil }.disabled(coverData == nil)
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
        .frame(width: 170)
    }

    private func labeled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption.weight(.semibold)).tracking(0.8).foregroundStyle(.secondary)
    }

    private var recordSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Record")
            Toggle("Wishlist: I don't own this record yet", isOn: $isWishlist)
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow {
                    labeled("Title") { TextField("Title", text: $title) }.gridCellColumns(2)
                    labeled("Artist") { TextField("Artist", text: $artist) }.gridCellColumns(2)
                }
                GridRow {
                    labeled("Label") { TextField("Label", text: $label) }.gridCellColumns(2)
                    labeled("Year") { TextField("Year", value: $year, format: .number.grouping(.never)) }
                    labeled("Catalog no.") { TextField("Catalog number", text: $catalogNumber) }
                }
                GridRow {
                    labeled("Barcode") {
                        HStack(spacing: 8) {
                            TextField("Barcode", text: $barcode)
                            Button("Look Up") { showLookup = true }
                                .help("Find this record on MusicBrainz and Discogs by Discogs ID, barcode, catalog number, or artist and title")
                        }
                    }
                    .gridCellColumns(2)
                    labeled("Discogs ID") {
                        TextField("e.g. r23966828", text: $discogsID)
                            // Pasting "[r4784982]" or a release link leaves just "r4784982".
                            .onChange(of: discogsID) { _, text in
                                if let id = VinylLookupQuery(discogsID: text).parsedDiscogsID, text != "r\(id)" { discogsID = "r\(id)" }
                            }
                    }
                    .gridCellColumns(2)
                }
            }
            .textFieldStyle(.roundedBorder)
            if let statusMessage { Text(statusMessage).font(.callout).foregroundStyle(.secondary) }
        }
    }

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Format")
            HStack(alignment: .bottom, spacing: 14) {
                labeled("Size") {
                    Picker("Size", selection: $sizeInches) {
                        Text("—").tag(Int?.none)
                        ForEach([7, 10, 12], id: \.self) { Text("\($0)\"").tag(Int?.some($0)) }
                    }
                    .labelsHidden().frame(width: 90)
                }
                labeled("Speed") {
                    Picker("Speed", selection: $speedRPM) {
                        Text("—").tag(Int?.none)
                        ForEach([33, 45, 78], id: \.self) { Text("\($0) RPM").tag(Int?.some($0)) }
                    }
                    .labelsHidden().frame(width: 110)
                }
                labeled("Discs") { Stepper("\(discCount)", value: $discCount, in: 1...20) }
                labeled("Colour / pressing") { TextField("e.g. Clear, 180g, first pressing", text: $pressing).textFieldStyle(.roundedBorder) }
            }
        }
    }

    /// Genres already used by other records, offered as quick picks.
    private var suggestedGenres: [String] {
        let used = Set(genres.map { $0.lowercased() })
        return sortedUnique(allRecords.flatMap(\.genres)).filter { !used.contains($0.lowercased()) }
    }

    private func commitGenres() {
        for name in newGenre.split(separator: ",") {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !genres.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            genres.append(trimmed)
        }
        newGenre = ""
    }

    private var genresSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Genres")
            if !genres.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(genres, id: \.self) { genre in
                        GenreChip(text: genre) { genres.removeAll { $0 == genre } }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Add a genre", text: $newGenre)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commitGenres)
                    .onChange(of: newGenre) { _, value in if value.contains(",") { commitGenres() } }
                    .frame(maxWidth: 260)
                Button("Add", action: commitGenres)
                    .disabled(newGenre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !suggestedGenres.isEmpty {
                    Menu("Existing") {
                        ForEach(suggestedGenres, id: \.self) { genre in Button(genre) { genres.append(genre) } }
                    }
                    .fixedSize()
                }
            }
        }
    }

    private var tracksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Tracks")
            ForEach($tracks) { $track in
                VinylTrackRow(track: $track) { tracks.removeAll { $0.id == track.id } }
            }
            Button {
                // Continue the numbering: after "A3" suggest "A4".
                tracks.append(VinylTrack(position: nextPosition()))
            } label: { Label("Add Track", systemImage: "plus") }
        }
    }

    /// Suggests the position after the last track, e.g. "A3" → "A4"; empty if it can't tell.
    private func nextPosition() -> String {
        guard let last = tracks.last?.position, let side = last.first, side.isLetter,
              let number = Int(last.dropFirst()) else { return "" }
        return "\(side)\(number + 1)"
    }

    private var purchaseSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Condition & purchase")
            HStack(alignment: .bottom, spacing: 14) {
                labeled("Media") { gradePicker($mediaGrade) }
                labeled("Sleeve") { gradePicker($sleeveGrade) }
                labeled("Price paid") {
                    TextField("Price", value: $pricePaid, format: .number.precision(.fractionLength(0...2)))
                        .textFieldStyle(.roundedBorder).frame(width: 100)
                }
                Toggle("Acquired", isOn: $hasDateAcquired)
                if hasDateAcquired {
                    DatePicker("Acquired", selection: $dateAcquired, displayedComponents: .date).labelsHidden()
                }
            }
        }
    }

    private func gradePicker(_ selection: Binding<String>) -> some View {
        Picker("Grade", selection: selection) {
            Text("Not graded").tag("")
            ForEach(VinylGrade.all, id: \.code) { Text("\($0.code) · \($0.name)").tag($0.code) }
        }
        .labelsHidden().frame(width: 190)
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Notes")
            TextEditor(text: $notes)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 90)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)))
        }
    }

    // MARK: Actions

    private func pasteImage() {
        let pasteboard = NSPasteboard.general
        let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
        if let data, let normalized = ImageTools.normalized(data) {
            coverData = normalized
            statusMessage = nil
        } else {
            statusMessage = "There's no image on the clipboard."
        }
    }

    private var lookupQuery: VinylLookupQuery {
        VinylLookupQuery(barcode: barcode, catalogNumber: catalogNumber, artist: artist, title: title, discogsID: discogsID)
    }

    /// Fills the empty fields from a chosen lookup result and downloads its cover if there is none yet.
    /// Nothing is saved until the user clicks Save.
    private func applyLookup(_ found: VinylMetadata, from sourceName: String, notices: [String]) {
        let before = VinylMetadata(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            year: year, genres: genres,
            catalogNumber: catalogNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            barcode: barcode.trimmingCharacters(in: .whitespacesAndNewlines),
            sizeInches: sizeInches, speedRPM: speedRPM,
            discCount: discCount > 1 ? discCount : nil, // 1 is the default, so it counts as empty.
            pressing: pressing.trimmingCharacters(in: .whitespacesAndNewlines),
            tracks: tracks, discogsID: lookupQuery.parsedDiscogsID)
        var merged = before
        merged.fill(from: found)

        title = merged.title
        artist = merged.artist
        label = merged.label
        year = merged.year
        genres = merged.genres
        catalogNumber = merged.catalogNumber
        barcode = merged.barcode
        sizeInches = merged.sizeInches
        speedRPM = merged.speedRPM
        discCount = merged.discCount ?? 1
        pressing = merged.pressing
        tracks = merged.tracks
        discogsID = merged.discogsID.map { "r\($0)" } ?? ""

        let changed = merged.changedFields(from: before)
        statusMessage = changed.isEmpty
            ? "\(sourceName) had nothing new to add."
            : "Filled in \(changed.joined(separator: ", ")) from \(sourceName). Review the details, then save."
        if !notices.isEmpty { statusMessage = ([statusMessage ?? ""] + notices).joined(separator: " ") }

        guard coverData == nil, let coverURL = found.coverURL else { return }
        Task {
            if let data = await VinylLookupService.coverData(from: coverURL), coverData == nil {
                coverData = data
                statusMessage = (statusMessage ?? "") + " Cover added."
            } else if coverData == nil {
                statusMessage = (statusMessage ?? "") + " No cover could be downloaded."
            }
        }
    }

    private func save() {
        let target = record ?? VinylRecord()
        if record == nil { context.insert(target) }
        target.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        target.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        target.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        target.year = year
        target.sizeInches = sizeInches
        target.speedRPM = speedRPM
        target.discCount = discCount
        target.pressing = pressing
        target.catalogNumber = catalogNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        target.barcode = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        target.mediaGrade = mediaGrade
        target.sleeveGrade = sleeveGrade
        target.pricePaid = pricePaid
        target.dateAcquired = hasDateAcquired ? dateAcquired : nil
        target.notes = notes
        target.coverData = coverData
        target.discogsID = lookupQuery.parsedDiscogsID
        // Drop rows the user added but left blank.
        target.tracks = tracks.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // Getting a wishlist record through the editor counts as acquiring it.
        if target.isWishlist && !isWishlist { target.markOwned() } else { target.isWishlist = isWishlist }
        commitGenres()
        target.genres = genres
        if record == nil { onSaved?(target) }
        dismiss()
    }
}

/// One editable track: position, title and length ("3:45").
private struct VinylTrackRow: View {
    @Binding var track: VinylTrack
    let onDelete: () -> Void
    /// Edited as text and only written back when it parses, so typing "3:" doesn't get rewritten.
    @State private var durationText: String

    init(track: Binding<VinylTrack>, onDelete: @escaping () -> Void) {
        _track = track
        self.onDelete = onDelete
        _durationText = State(initialValue: track.wrappedValue.durationText)
    }

    var body: some View {
        HStack(spacing: 8) {
            TextField("Pos.", text: $track.position).frame(width: 50)
            TextField("Title", text: $track.title)
            TextField("Length", text: $durationText).frame(width: 64)
                .onChange(of: durationText) { _, text in
                    let trimmed = text.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty { track.durationSeconds = nil }
                    else if let seconds = VinylTrack.seconds(from: trimmed) { track.durationSeconds = seconds }
                }
            Button(role: .destructive, action: onDelete) { Image(systemName: "minus.circle") }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove track")
        }
        .textFieldStyle(.roundedBorder)
    }
}

// MARK: - Lookup results

/// Small cover image loaded from a URL with the lookup User-Agent (Discogs' image servers expect one).
private struct VinylRemoteThumbnail: View {
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Theme.ink.opacity(0.08)
                    Image(systemName: "opticaldisc").foregroundStyle(Theme.secondary)
                }
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .task(id: url) {
            guard let url else { return }
            if let data = await VinylHTTP.image(from: url) { image = NSImage(data: data) }
        }
    }
}

/// Searches MusicBrainz and Discogs and lets the user pick the matching release.
struct VinylCandidatesSheet: View {
    let query: VinylLookupQuery
    /// Called with the chosen release's details, the name of its source, and notices about how they were obtained.
    let onSelect: (VinylMetadata, String, [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [VinylCandidate] = []
    @State private var notices: [String] = []
    @State private var errorMessage: String?
    @State private var isSearching = true
    @State private var loadingID: UUID?
    @State private var artist: String
    @State private var title: String

    init(query: VinylLookupQuery, onSelect: @escaping (VinylMetadata, String, [String]) -> Void) {
        self.query = query
        self.onSelect = onSelect
        _artist = State(initialValue: query.artist)
        _title = State(initialValue: query.title)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Look Up Record").font(Theme.serif(24)).padding(.top, 20)
            // Search by name when there is no barcode or Discogs ID.
            HStack(spacing: 8) {
                TextField("Artist", text: $artist).onSubmit(searchByName)
                TextField("Title", text: $title).onSubmit(searchByName)
                Button("Search", action: searchByName)
                    .disabled(artist.trimmingCharacters(in: .whitespaces).isEmpty && title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .textFieldStyle(.roundedBorder)
            .padding(.horizontal, 24).padding(.top, 12)
            Group {
                if isSearching {
                    ProgressView("Searching…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ContentUnavailableView("Lookup failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                } else {
                    results
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(width: 720, height: 560)
        .task {
            // Open with whatever the editor had; with nothing to go on, wait for the user to type.
            if query.isSearchable { await search(query) } else { isSearching = false }
        }
    }

    /// A search typed into the sheet uses only the names; the editor's barcode and IDs already had their turn.
    private func searchByName() {
        let byName = VinylLookupQuery(artist: artist, title: title)
        guard byName.isSearchable, !isSearching else { return }
        Task { await search(byName) }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ForEach(notices, id: \.self) { notice in
                Label(notice, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.top, 10)
            }
            if candidates.isEmpty {
                ContentUnavailableView("No matches", systemImage: "magnifyingglass",
                                       description: Text("Nothing was found. Try a different artist or title above, or fill in the details by hand."))
            } else {
                List(candidates) { candidate in row(candidate) }
            }
        }
    }

    private func row(_ candidate: VinylCandidate) -> some View {
        let metadata = candidate.metadata
        let details = [metadata.label, metadata.catalogNumber, metadata.year.map { String($0) }, metadata.formatSummary]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return HStack(spacing: 12) {
            Button { choose(candidate) } label: {
                HStack(spacing: 12) {
                    VinylRemoteThumbnail(url: metadata.coverURL)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(metadata.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        if !metadata.artist.isEmpty { Text(metadata.artist).foregroundStyle(Theme.secondary) }
                        Text(details.joined(separator: " · ")).font(.callout).foregroundStyle(Theme.secondary).lineLimit(2)
                        Text(candidate.sourceName).font(.caption.weight(.medium)).foregroundStyle(Theme.accent)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(loadingID != nil)

            if loadingID == candidate.id {
                ProgressView().controlSize(.small)
            } else if let url = candidate.sourceURL {
                Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                    .help("Open on \(candidate.sourceName)")
                    .accessibilityLabel("Open on \(candidate.sourceName)")
            }
        }
        .padding(.vertical, 4)
    }

    private func search(_ query: VinylLookupQuery) async {
        isSearching = true
        errorMessage = nil
        candidates = []
        notices = []
        do {
            let outcome = try await VinylLookupService.search(query)
            candidates = outcome.candidates
            notices = outcome.notices
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }

    /// Fetches the full record for the chosen release (one extra request for Discogs), then hands it back.
    private func choose(_ candidate: VinylCandidate) {
        loadingID = candidate.id
        Task {
            let details = await VinylLookupService.details(for: candidate)
            onSelect(details.metadata, candidate.sourceName, details.notices)
            dismiss()
        }
    }
}

// MARK: - Smart collections

struct VinylSmartCollectionsView: View {
    @Query(sort: \VinylSmartCollection.name) private var collections: [VinylSmartCollection]
    @Query private var records: [VinylRecord]
    @State private var showNew = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Smart Collections").font(Theme.serif(38))
                        Text("\(collections.count) smart \(collections.count == 1 ? "collection" : "collections")")
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Button { showNew = true } label: { Label("New Smart Collection", systemImage: "plus") }
                        .buttonStyle(PillButtonStyle())
                }
                if collections.isEmpty {
                    ContentUnavailableView("No smart collections yet", systemImage: "sparkles.rectangle.stack",
                                           description: Text("Collect records automatically by artist, genre, year or condition."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(collections) { collection in
                            NavigationLink(value: collection) { row(collection) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(40)
        }
        .sheet(isPresented: $showNew) { VinylSmartCollectionEditor(collection: nil) }
    }

    private func row(_ collection: VinylSmartCollection) -> some View {
        let matching = records.filter(collection.includes)
        return HStack(spacing: 18) {
            HStack(spacing: -22) {
                ForEach(Array(matching.prefix(3)), id: \.persistentModelID) { VinylCoverView(record: $0, width: 64) }
                if matching.isEmpty {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.ink.opacity(0.08)).frame(width: 64, height: 64)
                }
            }
            .frame(width: 130, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(collection.name).font(Theme.serif(20, weight: .medium))
                Text("\(matching.count) \(matching.count == 1 ? "record" : "records")")
                    .font(.system(size: 12).italic()).foregroundStyle(Theme.secondary)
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

struct VinylSmartCollectionDetailView: View {
    let collection: VinylSmartCollection
    @Query(sort: \VinylRecord.title) private var records: [VinylRecord]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var confirmDelete = false

    var body: some View {
        let matching = records.filter(collection.includes)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(collection.name).font(Theme.serif(38))
                    Text("\(matching.count) \(matching.count == 1 ? "record" : "records") · \(collection.ruleSummary)")
                        .foregroundStyle(Theme.secondary)
                }
                if matching.isEmpty {
                    Text("No records match these rules yet.").foregroundStyle(Theme.secondary)
                } else {
                    VinylGrid(records: matching)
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
        .sheet(isPresented: $showEditor) { VinylSmartCollectionEditor(collection: collection) }
        .confirmationDialog("Delete the collection “\(collection.name)”?", isPresented: $confirmDelete) {
            Button("Delete Collection", role: .destructive) {
                dismiss()
                context.delete(collection)
            }
        } message: {
            Text("The records stay in your collection.")
        }
    }
}

struct VinylSmartCollectionEditor: View {
    let collection: VinylSmartCollection?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var records: [VinylRecord]

    @State private var name: String
    @State private var artists: [String]
    @State private var genres: [String]
    @State private var requiresAllGenres: Bool
    @State private var useFrom: Bool
    @State private var useTo: Bool
    @State private var yearFrom: Int
    @State private var yearTo: Int
    @State private var mediaGrades: [String]

    init(collection: VinylSmartCollection?) {
        self.collection = collection
        let thisYear = Calendar.current.component(.year, from: .now)
        _name = State(initialValue: collection?.name ?? "")
        _artists = State(initialValue: collection?.artists ?? [])
        _genres = State(initialValue: collection?.genres ?? [])
        _requiresAllGenres = State(initialValue: collection?.requiresAllGenres ?? false)
        _useFrom = State(initialValue: collection?.yearFrom != nil)
        _useTo = State(initialValue: collection?.yearTo != nil)
        _yearFrom = State(initialValue: collection?.yearFrom ?? 1970)
        _yearTo = State(initialValue: collection?.yearTo ?? thisYear)
        _mediaGrades = State(initialValue: collection?.mediaGrades ?? [])
    }

    private var draft: VinylSmartCollection {
        let draft = VinylSmartCollection(name: name)
        apply(to: draft)
        return draft
    }

    var body: some View {
        let matchCount = records.filter(draft.includes).count
        VStack(spacing: 0) {
            Form {
                Section("Name") {
                    TextField("Collection name", text: $name, prompt: Text("Collection name")).labelsHidden().formField()
                }
                Section("Artists") {
                    picker(title: "Add artist", options: sortedUnique(records.map(\.artist)), selection: $artists)
                }
                Section("Genres") {
                    picker(title: "Add genre", options: sortedUnique(records.flatMap(\.genres)), selection: $genres)
                    if genres.count > 1 {
                        Picker("Match", selection: $requiresAllGenres) {
                            Text("Any of these genres").tag(false)
                            Text("All of these genres").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section("Release year") {
                    Toggle("From", isOn: $useFrom)
                    if useFrom {
                        TextField("Year", value: $yearFrom, format: .number.grouping(.never)).multilineTextAlignment(.trailing).formField()
                    }
                    Toggle("Until", isOn: $useTo)
                    if useTo {
                        TextField("Year", value: $yearTo, format: .number.grouping(.never)).multilineTextAlignment(.trailing).formField()
                    }
                }
                Section("Media condition") {
                    FlowLayout(spacing: 8) {
                        ForEach(VinylGrade.codes, id: \.self) { code in
                            let selected = mediaGrades.contains(code)
                            Button {
                                if selected { mediaGrades.removeAll { $0 == code } } else { mediaGrades.append(code) }
                            } label: { GenreChip(text: code, isSelected: selected) }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section {
                    Text("\(matchCount) \(matchCount == 1 ? "record matches" : "records match") right now").foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(collection == nil ? "Create Collection" : "Save", action: save)
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .frame(width: 520, height: 720)
    }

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
                ForEach(remaining, id: \.self) { option in Button(option) { selection.wrappedValue.append(option) } }
            }
            .disabled(remaining.isEmpty)
            .fixedSize()
        }
    }

    private func apply(to target: VinylSmartCollection) {
        target.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        target.artists = artists
        target.genres = genres
        target.requiresAllGenres = requiresAllGenres
        target.yearFrom = useFrom ? yearFrom : nil
        target.yearTo = useTo ? yearTo : nil
        target.mediaGrades = mediaGrades
    }

    private func save() {
        let target = collection ?? VinylSmartCollection()
        if collection == nil { context.insert(target) }
        apply(to: target)
        dismiss()
    }
}

// MARK: - Loans

struct VinylLoansView: View {
    @Query(sort: \VinylRecord.title) private var records: [VinylRecord]

    private var lentOut: [VinylRecord] { records.filter { $0.loanStatus == .lentOut } }
    private var borrowed: [VinylRecord] { records.filter { $0.loanStatus == .borrowed } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Loans").font(Theme.serif(38))
                    Text("Records you've lent out or borrowed").foregroundStyle(Theme.secondary)
                }
                if lentOut.isEmpty && borrowed.isEmpty {
                    ContentUnavailableView("Nothing on loan", systemImage: "arrow.left.arrow.right",
                                           description: Text("Open a record and choose Loan… to record who has it."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
                loanSection("Lent to friends", records: lentOut)
                loanSection("Borrowed from friends", records: borrowed)
            }
            .padding(40)
        }
    }

    @ViewBuilder
    private func loanSection(_ title: String, records: [VinylRecord]) -> some View {
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(Theme.serif(22))
                ForEach(records) { record in
                    HStack(spacing: 16) {
                        NavigationLink(value: record) {
                            HStack(spacing: 16) {
                                VinylCoverView(record: record, width: 52)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(record.title).font(.system(size: 14, weight: .medium))
                                    Text(detail(for: record)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button("Mark Returned") { record.returnLoan() }
                            .buttonStyle(PillButtonStyle(filled: false))
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
                    .foregroundStyle(Theme.ink)
                }
            }
        }
    }

    private func detail(for record: VinylRecord) -> String {
        let who = record.loanFriend.isEmpty ? "a friend" : record.loanFriend
        let verb = record.loanStatus == .lentOut ? "Lent to" : "Borrowed from"
        let since = record.loanDate.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return "\(verb) \(who)\(since)"
    }
}

// MARK: - Dashboard

struct VinylDashboardView: View {
    @Query private var records: [VinylRecord]

    private var owned: [VinylRecord] { records.filter { !$0.isWishlist } }

    var body: some View {
        let owned = owned
        let spent = owned.compactMap(\.pricePaid).reduce(0, +)
        let genreCounts = counts(owned.flatMap(\.genres))
        let artistCounts = counts(owned.map(\.artist))
        let decadeCounts = Dictionary(grouping: owned.compactMap(\.year), by: { $0 / 10 * 10 })
            .map { (label: "\($0.key)s", count: $0.value.count) }
            .sorted { $0.label < $1.label }
        let recent = Array(owned.sorted { $0.dateAdded > $1.dateAdded }.prefix(8))

        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Vinyl Dashboard").font(Theme.serif(38))
                    Text("A look at your collection").foregroundStyle(Theme.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 16)], spacing: 16) {
                    tile("\(owned.count)", "Records", "opticaldisc")
                    tile("\(owned.reduce(0) { $0 + max($1.discCount, 1) })", "Discs", "circle.circle")
                    tile("\(records.filter(\.isWishlist).count)", "On wishlist", "heart")
                    tile("\(records.filter(\.isOnLoan).count)", "On loan", "arrow.left.arrow.right")
                    if spent > 0 { tile(spent.formatted(.number.precision(.fractionLength(0...2))), "Total spent", "banknote") }
                }
                if owned.isEmpty {
                    ContentUnavailableView("No records yet", systemImage: "chart.bar",
                                           description: Text("Add records to see statistics here."))
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    HStack(alignment: .top, spacing: 32) {
                        barList("Top genres", Array(genreCounts.prefix(6)))
                        barList("Top artists", Array(artistCounts.prefix(6)))
                        barList("By decade", decadeCounts)
                    }
                    if !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Recently added").font(Theme.serif(22))
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 18) {
                                    ForEach(recent) { record in
                                        NavigationLink(value: record) { VinylCoverView(record: record, width: 120) }
                                            .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 8)
                            }
                        }
                    }
                }
            }
            .padding(40)
        }
    }

    private func counts(_ values: [String]) -> [(label: String, count: Int)] {
        Dictionary(grouping: values.filter { !$0.isEmpty }, by: { $0 })
            .map { (label: $0.key, count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label }
    }

    private func tile(_ value: String, _ label: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.accent.opacity(0.12)))
            Text(value).font(Theme.serif(32, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.ink.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func barList(_ title: String, _ items: [(label: String, count: Int)]) -> some View {
        if !items.isEmpty {
            let maxCount = max(items.map(\.count).max() ?? 1, 1)
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(Theme.serif(22))
                ForEach(items, id: \.label) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.label).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Text("\(item.count)").font(.system(size: 13, weight: .semibold))
                        }
                        GeometryReader { proxy in
                            Capsule().fill(Theme.accent.opacity(0.8))
                                .frame(width: max(6, proxy.size.width * CGFloat(item.count) / CGFloat(maxCount)))
                        }
                        .frame(height: 6)
                    }
                }
            }
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}
