import SwiftUI

/// The book at the top of an EPUB book's page. While the book is being read it lies open showing two pages
/// of its real text; otherwise it is closed and shows the cover. Changing between the two animates the
/// cover swinging open or shut.
struct EPUBBookDisplay: View {
    let book: Book
    @State private var progress: Double
    @State private var excerpt = ""

    init(book: Book) {
        self.book = book
        // Start in the right state without playing the animation.
        _progress = State(initialValue: book.isReading ? 1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Clicking the book opens or closes it; opening it marks the book as being read.
            Button { book.setReading(!book.isReading) } label: {
                OpenBook(book: book, excerpt: excerpt, progress: progress)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(book.isReading ? "Close the book" : "Open the book")
            .accessibilityLabel(book.isReading ? "Close \(book.title)" : "Open \(book.title)")

            if book.isReading, let text = progressText {
                VStack(alignment: .leading, spacing: 6) {
                    text.font(.system(size: 13))
                    ProgressView(value: book.epubProgress).tint(Theme.accent)
                }
                .frame(width: OpenBook.pageWidth * 2)
                .transition(.opacity)
            }
        }
        .onChange(of: book.isReading) { _, isReading in
            withAnimation(.easeInOut(duration: 1.0)) { progress = isReading ? 1 : 0 }
        }
        // Only reads the book's text while it's open; reloads when the reading position moves chapter.
        .task(id: "\(book.isReading)-\(book.epubChapter)") {
            guard book.isReading, let data = book.epubData else { return }
            let chapter = book.epubChapter
            let fraction = book.epubScroll
            excerpt = await Task.detached(priority: .utility) {
                (try? EPUBPackage.excerpt(from: data, chapter: chapter, fraction: fraction, limit: 1800)) ?? ""
            }.value
        }
    }

    /// "154 / 300 pages" when the page count is known, otherwise a percentage.
    private var progressText: Text? {
        guard book.epubProgress > 0.005 else { return nil }
        if let total = book.pageCount, total > 0 {
            let current = min(total, max(1, Int((book.epubProgress * Double(total)).rounded())))
            return Text("\(current)").bold().foregroundStyle(Theme.accent) + Text(" / \(total) pages")
        }
        return Text("\(Int((book.epubProgress * 100).rounded()))%").bold().foregroundStyle(Theme.accent) + Text(" read")
    }
}

/// Draws the book for a given amount of "openness" (0 = closed, 1 = open). Being `Animatable`, SwiftUI
/// calls `body` for every frame of the animation, so sizes and the page-turn are interpolated smoothly.
private struct OpenBook: View, Animatable {
    let book: Book
    let excerpt: String
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// Same as the cover's usual width, so the closed book is unchanged and only the open spread is wider.
    static let pageWidth: CGFloat = 230

    var body: some View {
        // The page size is the same open or closed, so the book keeps its height; the open spread sets it.
        let width = Self.pageWidth
        let height = width * 1.5

        ZStack(alignment: .topLeading) {
            // Stack of page edges under the open spread.
            // It only extends as far left as the turning cover has reached.
            let left = width + width * min(0, cos(progress * .pi))
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(red: 0.9, green: 0.88, blue: 0.83))
                .frame(width: width * 2 - left + 8, height: height + 6)
                .offset(x: left - 4, y: 5)
                .opacity(min(1, progress * 3))

            // Right-hand page, revealed as the cover lifts.
            TextPage(excerpt: excerpt, width: width, height: height, isRight: true)
                .offset(x: width)

            // The cover swings about the spine; its back is the left-hand page.
            ZStack {
                if progress < 0.5 {
                    CoverView(book: book, width: width)
                } else {
                    TextPage(excerpt: excerpt, width: width, height: height, isRight: false)
                        .scaleEffect(x: -1)  // so it reads correctly once the leaf has turned over
                }
                Color.black.opacity(0.25 * sin(progress * .pi))
            }
            .frame(width: width, height: height)
            .rotation3DEffect(.degrees(-180 * progress), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.25)
            .offset(x: width)
        }
        .frame(width: width * 2, height: height, alignment: .topLeading)
        // Closed, only the right half (the cover) is in frame; open, the whole spread is.
        .offset(x: -width * (1 - progress))
        .frame(width: width * (1 + progress), height: height + 6, alignment: .topLeading)
        .shadow(color: .black.opacity(0.25), radius: 20, x: -4, y: 14)
    }
}

#Preview("Opening") {
    let book = Book(title: "Frankenstein")
    let text = String(repeating: "It was on a dreary night of November that I beheld the accomplishment of my toils. ", count: 30)
    return HStack(alignment: .top, spacing: 30) {
        ForEach([0.0, 0.3, 0.7, 1.0], id: \.self) { value in
            OpenBook(book: book, excerpt: text, progress: value)
        }
    }
    .padding(40)
    .background(Theme.panel)
}

/// One page of printed text. The right page continues the left page's text where it leaves off.
private struct TextPage: View {
    let excerpt: String
    let width: CGFloat
    let height: CGFloat
    let isRight: Bool

    // Type metrics are fixed so the text doesn't reflow while the book is opening.
    private let textWidth: CGFloat = 172
    private let top: CGFloat = 32
    private let bottom: CGFloat = 27

    var body: some View {
        let area = height - top - bottom
        ZStack(alignment: .topLeading) {
            Color(red: 0.99, green: 0.97, blue: 0.92)

            Text(excerpt)
                .font(.system(size: 11, design: .serif))
                .lineSpacing(2.5)
                .foregroundStyle(Theme.ink.opacity(0.85))
                .frame(width: textWidth, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                // The right page shows the next screenful of the same text.
                .offset(y: isRight ? -area : 0)
                .frame(width: textWidth, height: area, alignment: .topLeading)
                .clipped()
                // Fades lines that are cut off by the page edge.
                .mask(LinearGradient(
                    stops: [
                        .init(color: isRight ? .clear : .black, location: 0),
                        .init(color: .black, location: isRight ? 0.06 : 0),
                        .init(color: .black, location: 0.88),
                        .init(color: isRight ? .black : .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom))
                .padding(.leading, (width - textWidth) / 2)
                .padding(.top, top)

            // Ornamental corners on the outer edge of the left page, like an illustrated edition.
            if !isRight {
                let size: CGFloat = 68
                let ink = Color(red: 0.16, green: 0.47, blue: 0.55).opacity(0.95)
                Image("ornament_corner_1")
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: size, height: size)
                    .foregroundStyle(ink)
                    .offset(x: 4, y: 4)
                Image("ornament_corner_1")
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: size, height: size)
                    .foregroundStyle(ink)
                    .scaleEffect(y: -1)  // the same corner flipped to sit at the bottom
                    .offset(x: 4, y: height - size - 4)
            }

            // Shading toward the spine.
            LinearGradient(
                colors: isRight ? [.black.opacity(0.22), .clear] : [.clear, .black.opacity(0.2)],
                startPoint: isRight ? .leading : .init(x: 0.7, y: 0.5),
                endPoint: isRight ? .init(x: 0.3, y: 0.5) : .trailing)
        }
        .frame(width: width, height: height)
        .clipped()
    }
}
