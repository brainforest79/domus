import SwiftUI
import AVFoundation
import Vision

/// Wraps an AVCaptureSession that detects EAN-13 (ISBN) barcodes via Vision and publishes them as a stream.
nonisolated final class BarcodeScanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    let codes: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private let queue = DispatchQueue(label: "BOOKS.scanner.session")
    private let videoQueue = DispatchQueue(label: "BOOKS.scanner.video")
    private var configured = false
    private var lastCode: String?
    private var lastCodeDate = Date.distantPast

    override init() {
        (codes, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    static var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    func start() {
        queue.async { [self] in
            configureIfNeeded()
            if configured, !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configureIfNeeded() {
        guard !configured,
              let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return }
        session.addInput(input)
        // The camera's built-in metadata output doesn't offer EAN-13 on macOS, so we
        // receive raw video frames and detect barcodes with Vision instead.
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: videoQueue)
        configured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.ean13]
        try? VNImageRequestHandler(cvPixelBuffer: pixelBuffer).perform([request])
        guard let code = request.results?.first?.payloadStringValue else { return }
        // Debounce repeated detections of the same barcode.
        if code == lastCode, Date.now.timeIntervalSince(lastCodeDate) < 3 { return }
        lastCode = code
        lastCodeDate = .now
        continuation.yield(code)
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        PreviewView(session: session)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// Hosts the preview layer as a sublayer that is sized in `layout()`. Mirroring is a transform on
    /// that sublayer, not on the view's own layer, so AppKit's layout isn't disturbed.
    private final class PreviewView: NSView {
        private let previewLayer: AVCaptureVideoPreviewLayer

        init(session: AVCaptureSession) {
            previewLayer = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: .zero)
            wantsLayer = true
            previewLayer.videoGravity = .resizeAspectFill
            // Mirror the preview like a mirror, so moving a book left moves it left on screen.
            // Only the preview is flipped; the frames Vision reads for barcodes are left untouched,
            // because a mirrored barcode can't be decoded.
            previewLayer.transform = CATransform3DMakeScale(-1, 1, 1)
            layer?.addSublayer(previewLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer.frame = bounds
            CATransaction.commit()
        }
    }
}

/// Sheet that scans an ISBN barcode (or accepts a typed ISBN) and looks it up online.
struct ScanSheet: View {
    enum Phase: Equatable {
        case starting, scanning, denied, noCamera
        case looking(String)
    }

    /// When set, every scanned or typed ISBN is checked against the library first. A match skips the
    /// online lookup entirely and is reported through `onDuplicate` instead of `onResult`.
    var findExisting: ((String) -> Book?)?
    var onDuplicate: ((Book) -> Void)?

    /// Called with the lookup result. Metadata only contains the ISBN if nothing was found.
    let onResult: (BookMetadata, _ found: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scanner = BarcodeScanner()
    @State private var phase: Phase = .starting
    @State private var manualISBN = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            Text("Scan ISBN")
                .font(Theme.serif(26))

            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.85))
                switch phase {
                case .starting:
                    ProgressView()
                case .scanning:
                    CameraPreview(session: scanner.session)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .frame(width: 280, height: 110)
                case .denied:
                    message("Camera access is turned off.\nEnable it in System Settings › Privacy & Security › Camera, or type the ISBN below.")
                case .noCamera:
                    message("No camera found.\nType the ISBN below.")
                case .looking(let isbn):
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Looking up \(isbn)…").foregroundStyle(.white)
                        Text("ISBN copied to the clipboard").font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
            .frame(width: 460, height: 300)

            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(Theme.accent)
            }

            HStack {
                TextField("Or type an ISBN", text: $manualISBN)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(lookupManual)
                Button("Look Up", action: lookupManual)
                    .buttonStyle(PillButtonStyle())
                    .disabled(!BookLookupService.isValidISBN(manualISBN))
            }
            .frame(width: 460)

            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .background(Theme.background)
        .task { await run() }
        .onDisappear { scanner.stop() }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding()
    }

    private func run() async {
        guard BarcodeScanner.hasCamera else { phase = .noCamera; return }
        guard await BarcodeScanner.requestAccess() else { phase = .denied; return }
        phase = .scanning
        scanner.start()
        for await code in scanner.codes {
            if case .looking = phase { continue }
            if BookLookupService.isValidISBN(code) { await lookup(code) }
        }
    }

    private func lookupManual() {
        guard BookLookupService.isValidISBN(manualISBN) else { return }
        let isbn = manualISBN
        Task { await lookup(isbn) }
    }

    private func lookup(_ rawISBN: String) async {
        let isbn = BookLookupService.normalize(rawISBN)
        errorMessage = nil
        phase = .looking(isbn)
        scanner.stop()
        // Keep the scanned ISBN on the clipboard so it can be pasted anywhere else.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(isbn, forType: .string)
        // Look in the library first: no need to go online for a book that is already here.
        if let existing = findExisting?(isbn) {
            onDuplicate?(existing)
            dismiss()
            return
        }
        do {
            if let metadata = try await BookLookupService.lookup(isbn: isbn) {
                onResult(metadata, true)
            } else {
                onResult(BookMetadata(isbn: isbn), false)
            }
            dismiss()
        } catch {
            errorMessage = "Lookup failed: \(error.localizedDescription)"
            phase = BarcodeScanner.hasCamera ? .scanning : .noCamera
            scanner.start()
        }
    }
}
