import SwiftUI

/// Drives the "new book flies onto the shelf" animation.
///
/// Flow: the saved book's cover appears large in the middle of the window, then flies to its
/// slot in the "Recently Added" shelf on Home. The shelf card stays hidden until the cover lands.
@Observable
final class BookArrival {
    enum Phase { case center, shelf }

    /// The book currently flying; its shelf card is hidden until the flight ends.
    private(set) var book: Book?
    private(set) var phase: Phase = .center
    /// Frame of the book's shelf card in the "app" coordinate space, reported by `HomeView`.
    var target: CGRect?

    private var task: Task<Void, Never>?

    var isActive: Bool { book != nil }

    func isFlying(_ other: Book) -> Bool { book === other }

    func start(_ newBook: Book) {
        task?.cancel()
        target = nil
        phase = .center
        withAnimation(.spring(duration: 0.45, bounce: 0.3)) { book = newBook }

        task = Task {
            // Let the editor sheet finish dismissing and give the viewer a moment with the cover.
            try? await Task.sleep(for: .milliseconds(900))
            // The shelf card reports its frame once the new book shows up in the query.
            var attempts = 0
            while target == nil, attempts < 10, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                attempts += 1
            }
            guard !Task.isCancelled else { return }
            if target != nil {
                withAnimation(.spring(duration: 0.75, bounce: 0.15)) { phase = .shelf }
                try? await Task.sleep(for: .milliseconds(800))
            }
            guard !Task.isCancelled else { return }
            book = nil
            target = nil
            phase = .center
        }
    }
}

/// Full-window overlay that draws the flying cover. Lives above everything and ignores clicks.
struct BookArrivalOverlay: View {
    let arrival: BookArrival

    var body: some View {
        GeometryReader { geo in
            if let book = arrival.book {
                let origin = geo.frame(in: .named("app")).origin
                let landed = arrival.phase == .shelf
                let target = landed ? arrival.target : nil
                let width = target?.width ?? 220
                let position = target.map { CGPoint(x: $0.minX - origin.x, y: $0.minY - origin.y) }
                    ?? CGPoint(x: (geo.size.width - width) / 2, y: (geo.size.height - width * 1.5) / 2)

                CoverView(book: book, width: width)
                    .rotationEffect(.degrees(target == nil ? -5 : 0))
                    .offset(x: position.x, y: position.y)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
    }
}
