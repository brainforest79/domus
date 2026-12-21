import SwiftUI
import SwiftData
import AVFoundation

/// Landing page of the Vinyl group: greeting, scan / add buttons, a few numbers and the newest records.
struct VinylHomeView: View {
    @Query(sort: \VinylRecord.dateAdded, order: .reverse) private var records: [VinylRecord]
    let onScan: () -> Void
    let onAdd: () -> Void

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    private var owned: [VinylRecord] { records.filter { !$0.isWishlist } }
    private var onLoan: [VinylRecord] { owned.filter(\.isOnLoan) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                hero
                if !records.isEmpty {
                    stats
                    shelf("Recently Added", records: Array(owned.prefix(12)))
                    if !onLoan.isEmpty { shelf("On Loan", records: onLoan) }
                }
            }
            .padding(40)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(greeting),\nhappy listening.").font(Theme.serif(44))
            Text(owned.isEmpty
                 ? "Your shelves are empty. Scan the barcode of a record to start your collection."
                 : "You have \(owned.count) \(owned.count == 1 ? "record" : "records") in your collection. Pick up where you left off, or add a new find.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink.opacity(0.8))
                .frame(maxWidth: 380, alignment: .leading)
            HStack {
                Button { onScan() } label: { Label("Scan a Record", systemImage: "barcode.viewfinder") }
                    .buttonStyle(PillButtonStyle())
                Button { onAdd() } label: { Label("Add Manually", systemImage: "plus") }
                    .buttonStyle(PillButtonStyle(filled: false))
            }
        }
    }

    private var stats: some View {
        HStack(spacing: 16) {
            stat("Records", owned.count)
            stat("Artists", Set(owned.map { $0.artist.lowercased() }.filter { !$0.isEmpty }).count)
            stat("Wishlist", records.count - owned.count)
            stat("On loan", onLoan.count)
        }
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(Theme.serif(30))
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
        .foregroundStyle(Theme.ink)
    }

    private func shelf(_ title: String, records: [VinylRecord]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(Theme.serif(24))
            HorizontalShelf {
                LazyHStack(alignment: .top, spacing: 28) {
                    ForEach(records) { record in
                        NavigationLink(value: record) {
                            VStack(alignment: .leading, spacing: 8) {
                                VinylCoverView(record: record, width: 140)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.title.isEmpty ? "Untitled" : record.title)
                                        .font(.system(size: 13, weight: .semibold)).lineLimit(2)
                                    if !record.artist.isEmpty {
                                        Text(record.artist).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                                    }
                                }
                                .frame(width: 140, alignment: .leading)
                            }
                            .foregroundStyle(Theme.ink)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 10)
            }
        }
    }
}

/// Sheet that scans a record's barcode with the camera (or accepts a typed one) and hands it back.
struct VinylScanSheet: View {
    private enum Phase { case starting, scanning, denied, noCamera }

    /// Called with the digits of the scanned or typed barcode.
    let onScan: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scanner = BarcodeScanner()
    @State private var phase: Phase = .starting
    @State private var manualCode = ""

    /// Record barcodes are EAN-13, UPC-A (12 digits) or, rarely, EAN-8.
    private static func isValid(_ digits: String) -> Bool { [8, 12, 13].contains(digits.count) }

    private var typedDigits: String { manualCode.filter(\.isNumber) }

    var body: some View {
        VStack(spacing: 16) {
            Text("Scan Record Barcode").font(Theme.serif(26))

            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.85))
                switch phase {
                case .starting:
                    ProgressView()
                case .scanning:
                    CameraPreview(session: scanner.session).clipShape(RoundedRectangle(cornerRadius: 14))
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 2).frame(width: 280, height: 110)
                case .denied:
                    message("Camera access is turned off.\nEnable it in System Settings › Privacy & Security › Camera, or type the barcode below.")
                case .noCamera:
                    message("No camera found.\nType the barcode below.")
                }
            }
            .frame(width: 460, height: 300)

            HStack {
                TextField("Or type a barcode", text: $manualCode)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(useTyped)
                Button("Look Up", action: useTyped)
                    .buttonStyle(PillButtonStyle())
                    .disabled(!Self.isValid(typedDigits))
            }
            .frame(width: 460)

            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .background(Theme.background)
        .task { await run() }
        .onDisappear { scanner.stop() }
    }

    private func message(_ text: String) -> some View {
        Text(text).multilineTextAlignment(.center).foregroundStyle(.white).padding()
    }

    private func run() async {
        guard BarcodeScanner.hasCamera else { phase = .noCamera; return }
        guard await BarcodeScanner.requestAccess() else { phase = .denied; return }
        phase = .scanning
        scanner.start()
        for await code in scanner.codes where Self.isValid(code) {
            finish(code)
            return
        }
    }

    private func useTyped() {
        guard Self.isValid(typedDigits) else { return }
        finish(typedDigits)
    }

    private func finish(_ code: String) {
        scanner.stop()
        onScan(code)
        dismiss()
    }
}
