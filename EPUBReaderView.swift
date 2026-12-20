import SwiftUI
import WebKit

/// Navigation value that opens the reader for a book.
struct ReadRoute: Hashable {
    let book: Book
}

enum ReaderTheme: String, CaseIterable, Identifiable {
    case light = "Light", sepia = "Sepia", dark = "Dark"
    var id: String { rawValue }

    var background: String {
        switch self {
        case .light: "#fdfcf9"
        case .sepia: "#f4ecd8"
        case .dark: "#1c1c1e"
        }
    }

    var foreground: String {
        switch self {
        case .light: "#1c2033"
        case .sepia: "#5b4636"
        case .dark: "#e5e5e7"
        }
    }

    var link: String {
        switch self {
        case .light, .sepia: "#c0392b"
        case .dark: "#ff8a80"
        }
    }

    var swatch: Color { Color(hex: background) }
}

/// How the book's text is laid out on screen.
enum ReaderLayout: String, CaseIterable, Identifiable {
    case spread, single, scroll
    var id: String { rawValue }

    var title: String {
        switch self {
        case .spread: "Two Pages"
        case .single: "Single Page"
        case .scroll: "Continuous Scroll"
        }
    }

    var symbol: String {
        switch self {
        case .spread: "book"
        case .single: "doc.text"
        case .scroll: "scroll"
        }
    }

    var isPaged: Bool { self != .scroll }
}

private extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

/// Position information sent up from the web page.
struct ReaderReport {
    /// Position within the chapter, 0...1.
    let fraction: Double
    /// Current and total page within the chapter (both 0 in scroll layout).
    let page: Int
    let pages: Int
}

// MARK: - Model

@MainActor @Observable
final class EPUBReaderModel {
    enum State { case loading, ready, failed(String) }

    private(set) var state = State.loading
    private(set) var package: EPUBPackage?
    private(set) var root: URL?
    private(set) var index = 0
    /// Position to restore when the current chapter finishes loading (1 = the very end).
    private(set) var restoreScroll = 0.0
    private(set) var scroll = 0.0
    private(set) var page = 0
    private(set) var pages = 0
    /// Lets the model ask the web page to turn its page.
    let commander = WebCommander()

    var chapterCount: Int { package?.spine.count ?? 0 }

    var fileURL: URL? {
        guard let package, let root, package.spine.indices.contains(index) else { return nil }
        return package.spine[index].split(separator: "/").reduce(root) { $0.appendingPathComponent(String($1)) }
    }

    var progress: Double {
        guard chapterCount > 0 else { return 0 }
        return min(1, (Double(index) + scroll) / Double(chapterCount))
    }

    var atBookStart: Bool { index == 0 && page <= 1 }
    var atBookEnd: Bool { index >= chapterCount - 1 && pages > 0 && page >= pages }

    func load(data: Data, chapter: Int, scroll: Double) async {
        do {
            let result = try await Task.detached(priority: .userInitiated) { try EPUBImport.unpack(data) }.value
            package = result.package
            root = result.root
            index = min(max(chapter, 0), result.package.spine.count - 1)
            restoreScroll = scroll
            self.scroll = scroll
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Jumps to a chapter, at its start or (when paging backwards) its last page.
    func go(to newIndex: Int, atEnd: Bool = false) {
        guard newIndex >= 0, newIndex < chapterCount, newIndex != index else { return }
        index = newIndex
        restoreScroll = atEnd ? 1 : 0
        scroll = 0
        page = 0
        pages = 0
    }

    func go(toFile url: URL) -> Bool {
        guard let package, let root else { return false }
        let prefix = root.path + "/"
        let path = url.resolvingSymlinksInPath().path
        guard path.hasPrefix(prefix), let target = package.spine.firstIndex(of: String(path.dropFirst(prefix.count))) else { return false }
        go(to: target)
        return true
    }

    /// Turns one page; at a chapter edge continues into the neighbouring chapter.
    func turnPage(_ direction: Int) async {
        if await commander.turn(direction) { return }
        go(to: index + direction, atEnd: direction < 0)
    }

    func report(_ report: ReaderReport) {
        scroll = min(max(report.fraction, 0), 1)
        page = report.page
        pages = report.pages
    }

    func cleanup() {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }
}

/// Sends commands to the live web view.
@MainActor
final class WebCommander {
    weak var web: WKWebView?

    /// Returns false only when the page reports it is already at its first/last page.
    func turn(_ direction: Int) async -> Bool {
        guard let web else { return true }
        do {
            let result = try await web.evaluateJavaScript("__domus.turn(\(direction))")
            return (result as? Bool) ?? true
        } catch {
            // The page isn't ready yet; ignore the request rather than skipping a chapter.
            return true
        }
    }
}

// MARK: - Reader

struct EPUBReaderView: View {
    @Bindable var book: Book
    @State private var model = EPUBReaderModel()
    @AppStorage("epubFontScale") private var fontScale = 1.0
    @AppStorage("epubTheme") private var themeName = ReaderTheme.light.rawValue
    @AppStorage("epubLayout") private var layoutName = ReaderLayout.spread.rawValue

    private var theme: ReaderTheme { ReaderTheme(rawValue: themeName) ?? .light }
    private var layout: ReaderLayout { ReaderLayout(rawValue: layoutName) ?? .spread }

    var body: some View {
        VStack(spacing: 0) {
            switch model.state {
            case .loading:
                ProgressView("Opening book…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView("Can't open this book", systemImage: "exclamationmark.triangle", description: Text(message))
            case .ready:
                controls
                Divider()
                ZStack {
                    if let url = model.fileURL, let root = model.root {
                        EPUBWebView(
                            fileURL: url,
                            root: root,
                            fontScale: fontScale,
                            theme: theme,
                            layout: layout,
                            restoreScroll: model.restoreScroll,
                            commander: model.commander,
                            onReport: { model.report($0); save() },
                            onTurn: { direction in Task { await model.turnPage(direction) } },
                            onInternalLink: { model.go(toFile: $0) }
                        )
                    }
                    if layout.isPaged { pageArrows }
                }
                footer
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
                    .tint(Theme.accent)
            }
        }
        .background(theme.swatch)
        .navigationTitle(book.title)
        .task {
            guard let data = book.epubData else { return }
            await model.load(data: data, chapter: book.epubChapter, scroll: book.epubScroll)
            // Opening a book you haven't finished means you're reading it now.
            if !book.isRead && !book.isReading && !book.isDNF { book.setReading(true) }
        }
        .onChange(of: model.index) { save() }
        .onDisappear {
            save()
            model.cleanup()
        }
    }

    private func save() {
        book.epubChapter = model.index
        book.epubScroll = model.scroll
        book.epubProgress = model.progress
    }

    /// Chevrons at the left and right edges, like the page-turn arrows of a printed book.
    private var pageArrows: some View {
        HStack {
            Button { Task { await model.turnPage(-1) } } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(model.atBookStart)
                .help("Previous page (←)")
            Spacer()
            Button { Task { await model.turnPage(1) } } label: { Image(systemName: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(model.atBookEnd)
                .help("Next page (→)")
        }
        .buttonStyle(.plain)
        .font(.system(size: 22, weight: .light))
        .foregroundStyle(Theme.ink.opacity(0.55))
        .padding(.horizontal, 12)
    }

    private var footer: some View {
        Text(footerText)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Theme.ink.opacity(0.5))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
    }

    private var footerText: String {
        let chapter = model.package?.chapterTitle(at: model.index) ?? ""
        guard layout.isPaged, model.pages > 0 else { return chapter }
        let left = model.pages - model.page
        let remaining = left == 0 ? "last page of chapter" : left == 1 ? "1 page left in chapter" : "\(left) pages left in chapter"
        return "Page \(model.page) of \(model.pages) · \(remaining)"
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button { model.go(to: model.index - 1) } label: { Image(systemName: "backward.end") }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(model.index == 0)
                .help("Previous chapter (⌘←)")
            Button { model.go(to: model.index + 1) } label: { Image(systemName: "forward.end") }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(model.index >= model.chapterCount - 1)
                .help("Next chapter (⌘→)")

            Menu {
                if let package = model.package, !package.toc.isEmpty {
                    ForEach(package.toc) { entry in
                        Button(entry.title) { model.go(to: entry.spineIndex) }
                    }
                } else {
                    ForEach(0..<model.chapterCount, id: \.self) { i in
                        Button("Chapter \(i + 1)") { model.go(to: i) }
                    }
                }
            } label: {
                Text(model.package?.chapterTitle(at: model.index) ?? "")
                    .lineLimit(1)
                    .frame(maxWidth: 360, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            Text("\(Int((model.progress * 100).rounded()))%")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.secondary)

            Picker("Layout", selection: $layoutName) {
                ForEach(ReaderLayout.allCases) { option in
                    Image(systemName: option.symbol)
                        .help(option.title)
                        .accessibilityLabel(option.title)
                        .tag(option.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 120)
            .help("Page layout")

            Button { fontScale = max(0.7, fontScale - 0.1) } label: { Image(systemName: "textformat.size.smaller") }
                .disabled(fontScale <= 0.7)
                .help("Smaller text")
            Button { fontScale = min(2.0, fontScale + 0.1) } label: { Image(systemName: "textformat.size.larger") }
                .disabled(fontScale >= 2.0)
                .help("Larger text")

            Menu {
                ForEach(ReaderTheme.allCases) { option in
                    Button {
                        themeName = option.rawValue
                    } label: {
                        Label(option.rawValue, systemImage: option == theme ? "checkmark.circle.fill" : "circle")
                    }
                }
            } label: {
                Image(systemName: "circle.lefthalf.filled")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Theme")
        }
        .buttonStyle(.plain)
        .font(.system(size: 14))
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

// MARK: - Web view

struct EPUBWebView: NSViewRepresentable {
    let fileURL: URL
    let root: URL
    let fontScale: Double
    let theme: ReaderTheme
    let layout: ReaderLayout
    let restoreScroll: Double
    let commander: WebCommander
    let onReport: (ReaderReport) -> Void
    /// Called when the page asks for a page turn (trackpad swipe or mouse wheel).
    let onTurn: (Int) -> Void
    /// Called for links to other files in the book; return true if handled (the web view won't navigate).
    let onInternalLink: (URL) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(WeakScriptHandler(context.coordinator), name: "reader")
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        context.coordinator.parent = self
        commander.web = web
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        commander.web = web
        web.pageZoom = fontScale

        if coordinator.loadedURL != fileURL {
            coordinator.loadedURL = fileURL
            coordinator.pendingScroll = restoreScroll
            coordinator.installScripts(in: web)
            web.loadFileURL(fileURL, allowingReadAccessTo: root)
        } else if coordinator.appliedStyle != styleKey {
            // Same chapter, new layout or theme: reconfigure in place, keeping the reading position.
            coordinator.installScripts(in: web)
            web.evaluateJavaScript("__domus.configure(\(configJSON));")
        }
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeAllUserScripts()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "reader")
    }

    var styleKey: String { "\(fontScale)-\(theme.rawValue)-\(layout.rawValue)" }

    private var configJSON: String {
        let config = ["layout": layout.rawValue, "bg": theme.background, "fg": theme.foreground, "link": theme.link]
        guard let data = try? JSONSerialization.data(withJSONObject: config),
              let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// Runs inside every chapter: styles it and, for the paged layouts, splits it into columns
    /// that are scrolled one page (or spread) at a time. Page geometry is computed in CSS pixels,
    /// which stay consistent under the web view's page zoom.
    private static let runtime = #"""
    (function () {
        var d = { cfg: __CONFIG__, fraction: 0, page: 0, pages: 1 };
        var style = document.createElement('style');
        style.id = 'domus-style';
        document.documentElement.appendChild(style);
        var handler = window.webkit.messageHandlers.reader;

        function paged() { return d.cfg.layout !== 'scroll'; }
        function columns() { return d.cfg.layout === 'spread' ? 2 : 1; }
        function scroller() { return document.scrollingElement || document.documentElement; }
        function pageCount() { return d.pages; }
        function currentPage() { return d.page; }
        function scrollRange() { return scroller().scrollHeight - window.innerHeight; }

        // Pages are shown by sliding the column strip with a transform rather than scrolling it:
        // a scroll position is clamped to the end of the content, which shifted the last pages sideways.
        function measure() {
            var body = document.body;
            if (!body) return;
            body.style.transform = 'none';
            d.pages = paged() ? Math.max(1, Math.ceil((scroller().scrollWidth - 1) / window.innerWidth)) : 1;
        }
        function show(page) {
            var body = document.body;
            if (!body) return;
            d.page = Math.min(d.pages - 1, Math.max(0, page));
            body.style.transformOrigin = '0 0';
            body.style.transform = d.page === 0 ? 'none' : 'translateX(' + (-d.page * window.innerWidth) + 'px)';
        }
        function fractionNow() {
            if (paged()) return currentPage() / pageCount();
            var range = scrollRange();
            return range > 0 ? window.scrollY / range : 0;
        }

        function css() {
            var c = d.cfg, W = window.innerWidth, H = window.innerHeight;
            var base = 'html,body{background:' + c.bg + ' !important;color:' + c.fg + ' !important;}' +
                'body *{color:inherit !important;background-color:transparent !important;}' +
                'a,a *{color:' + c.link + ' !important;}' +
                'img,svg,video{max-width:100% !important;height:auto;}';
            if (!paged()) {
                return base + 'html{overflow:auto !important;}' +
                    'body{max-width:42em;margin:0 auto !important;padding:2.5em 2em 4em !important;line-height:1.6;}';
            }
            // Each page is W/n wide; text columns are inset so a spread reads like an open book.
            var n = columns(), v = 44;
            var p = Math.max(40, (W / n - 560) / 2);
            return base + 'html{height:100% !important;overflow:hidden !important;}' +
                'body{margin:0 !important;box-sizing:content-box !important;' +
                'width:' + (W - 2 * p) + 'px !important;height:' + (H - 2 * v) + 'px !important;' +
                'padding:' + v + 'px ' + p + 'px !important;' +
                'column-count:' + n + ' !important;column-gap:' + (2 * p) + 'px !important;column-fill:auto !important;line-height:1.55;}' +
                'img,svg,video{max-height:' + (H - 2 * v) + 'px !important;object-fit:contain;break-inside:avoid;}' +
                'h1,h2,h3,h4{break-after:avoid;}';
        }

        function apply() { style.textContent = css(); }

        function report() {
            handler.postMessage({ f: d.fraction, page: paged() ? currentPage() + 1 : 0, pages: paged() ? pageCount() : 0 });
        }

        function restore(f) {
            measure();
            if (paged()) {
                var count = pageCount();
                scroller().scrollLeft = 0;
                scroller().scrollTop = 0;
                show(Math.floor(f * count + 0.001));
            } else {
                d.page = 0;
                window.scrollTo(0, Math.max(0, scrollRange()) * f);
            }
            d.fraction = fractionNow();
        }

        window.__domus = {
            configure: function (cfg) {
                var f = d.fraction;
                d.cfg = cfg;
                apply();
                restore(f);
                report();
            },
            restore: function (f) { restore(f); report(); },
            report: report,
            // Returns false when already at the first/last page so the app can change chapter.
            turn: function (dir) {
                if (!paged()) return true;
                var page = currentPage() + dir;
                if (page < 0 || page >= pageCount()) return false;
                show(page);
                d.fraction = fractionNow();
                report();
                return true;
            }
        };

        var timer = null;
        window.addEventListener('scroll', function () {
            if (paged() || timer) return;
            timer = setTimeout(function () { timer = null; d.fraction = fractionNow(); report(); }, 300);
        }, { passive: true });

        window.addEventListener('resize', function () {
            var f = d.fraction;
            apply();
            restore(f);
            report();
        });

        var cooling = false;
        window.addEventListener('wheel', function (e) {
            if (!paged() || e.ctrlKey) return;
            e.preventDefault();
            var delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
            if (cooling || Math.abs(delta) < 12) return;
            cooling = true;
            setTimeout(function () { cooling = false; }, 450);
            handler.postMessage({ turn: delta > 0 ? 1 : -1 });
        }, { passive: false });

        apply();
    })();
    """#

    var runtimeScript: String {
        Self.runtime.replacingOccurrences(of: "__CONFIG__", with: configJSON)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: EPUBWebView?
        var loadedURL: URL?
        var appliedStyle = ""
        var pendingScroll = 0.0

        func installScripts(in web: WKWebView) {
            guard let parent else { return }
            let controller = web.configuration.userContentController
            controller.removeAllUserScripts()
            controller.addUserScript(WKUserScript(source: parent.runtimeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            appliedStyle = parent.styleKey
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            let fraction = pendingScroll
            pendingScroll = 0
            web.evaluateJavaScript("__domus.restore(\(fraction));")
        }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            if url.isFileURL {
                // Links within the current chapter (footnotes, anchors) behave normally;
                // links to other chapters go through the reader so progress stays in sync.
                if url.resolvingSymlinksInPath().path == loadedURL?.resolvingSymlinksInPath().path { return .allow }
                return (parent?.onInternalLink(url) ?? false) ? .cancel : .allow
            }
            if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            return .cancel
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if let turn = (body["turn"] as? NSNumber)?.intValue {
                parent?.onTurn(turn)
            } else if let fraction = (body["f"] as? NSNumber)?.doubleValue {
                parent?.onReport(ReaderReport(
                    fraction: fraction,
                    page: (body["page"] as? NSNumber)?.intValue ?? 0,
                    pages: (body["pages"] as? NSNumber)?.intValue ?? 0))
            }
        }
    }
}

/// Keeps the web view's content controller from retaining the coordinator.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    private weak var target: EPUBWebView.Coordinator?

    init(_ target: EPUBWebView.Coordinator) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
