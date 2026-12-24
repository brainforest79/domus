import SwiftUI
import AppKit

/// Warm paper palette and shared styling, inspired by the design mockups.
enum Theme {
    static let background = Color(red: 0.945, green: 0.933, blue: 0.890)
    static let panel = Color(red: 0.985, green: 0.978, blue: 0.955)
    static let accent = Color(red: 0.88, green: 0.40, blue: 0.42)
    static let ink = Color(red: 0.11, green: 0.13, blue: 0.20)
    static let secondary = Color(red: 0.11, green: 0.13, blue: 0.20).opacity(0.6)

    static func serif(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

/// The two-line hero message shown on a landing page, worded for the time of day.
/// To support a new kind of collection, add a case to `Activity` and its lines to `closing(for:)`.
enum Greeting {
    enum Activity { case reading, listening }

    private enum Period { case morning, afternoon, evening, night }

    private static func period(at date: Date) -> Period {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: .morning
        case 12..<18: .afternoon
        case 18..<22: .evening
        default: .night
        }
    }

    static func text(for activity: Activity, at date: Date = .now) -> String {
        let period = period(at: date)
        let opening = switch period {
        case .morning: "Good morning"
        case .afternoon: "Good afternoon"
        case .evening: "Good evening"
        case .night: "Still up"
        }
        return "\(opening),\n\(closing(for: activity, period: period))"
    }

    private static func closing(for activity: Activity, period: Period) -> String {
        switch (activity, period) {
        case (.reading, .morning): "start the day with a chapter."
        case (.reading, .afternoon): "time for a quiet chapter."
        case (.reading, .evening): "unwind with a good book."
        case (.reading, .night): "one more chapter, then sleep."
        case (.listening, .morning): "put on something gentle."
        case (.listening, .afternoon): "spin something good."
        case (.listening, .evening): "unwind with a record."
        case (.listening, .night): "one more side, then sleep."
        }
    }
}

/// Dark rounded button like "Start reading" in the mockups.
struct PillButtonStyle: ButtonStyle {
    var filled = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .foregroundStyle(filled ? Color.white : Theme.ink)
            .background(Capsule().fill(filled ? Theme.ink : Color.white.opacity(0.7)))
            .overlay(Capsule().strokeBorder(Theme.ink.opacity(filled ? 0 : 0.2)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
    }
}

/// Makes a text field in a dialog easy to spot: a white box with a visible outline that turns
/// accent-coloured and thicker while the field is being edited. Apply it to a `TextField`
/// (or a row containing one) and hide the field's label with `.labelsHidden()`.
struct FormFieldModifier: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .focused($isFocused)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isFocused ? Theme.accent : Theme.ink.opacity(0.25), lineWidth: isFocused ? 2 : 1)
            )
            .shadow(color: Theme.accent.opacity(isFocused ? 0.25 : 0), radius: 4)
            .animation(.easeOut(duration: 0.12), value: isFocused)
    }
}

extension View {
    func formField() -> some View { modifier(FormFieldModifier()) }
}

/// Small round icon button (bookmark / share style).
struct CircleIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .frame(width: 34, height: 34)
            .foregroundStyle(Theme.ink)
            .background(Circle().fill(Color.white.opacity(0.7)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Lays children out left to right, wrapping onto new lines when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(in: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(in: bounds.width, subviews: subviews)
        for (index, origin) in result.origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(in width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}

/// A rounded genre tag; pass `onRemove` to show an × button.
struct GenreChip: View {
    let text: String
    var onRemove: (() -> Void)?
    /// Highlights the chip, for chips used as filter toggles.
    var isSelected = false

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(text)")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(isSelected ? Color.white : Theme.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(isSelected ? Theme.ink : Theme.ink.opacity(0.08)))
        .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.12)))
    }
}

/// Book cover with shadow; falls back to a generated cover when no image is set.
struct CoverView: View {
    let book: Book
    var width: CGFloat = 130

    var body: some View {
        Group {
            if let data = book.coverData, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        // Wishlist books (not owned yet) are faded with a dashed outline and no shadow.
        .saturation(book.isWishlist ? 0.25 : 1)
        .opacity(book.isWishlist ? 0.6 : 1)
        .overlay {
            if book.isWishlist {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Theme.ink.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            }
        }
        .shadow(color: .black.opacity(book.isWishlist ? 0 : 0.25), radius: width / 16, x: 0, y: width / 22)
    }

    private var placeholder: some View {
        let hue = Double(abs(book.title.hashValue) % 360) / 360
        return ZStack {
            Color(hue: hue, saturation: 0.35, brightness: 0.45)
            VStack(spacing: 6) {
                Text(book.title.isEmpty ? "Untitled" : book.title)
                    .font(Theme.serif(width / 8.5, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(5)
                if let author = book.authorList.first {
                    Text(author)
                        .font(.system(size: width / 12))
                        .opacity(0.8)
                        .lineLimit(2)
                }
            }
            .foregroundStyle(.white)
            .padding(width / 9)
        }
    }
}

nonisolated enum ImageTools {
    /// Prepares a cover for storage without losing quality where possible:
    /// - JPEG/PNG images that fit within `maxDimension` are stored byte-for-byte (no re-encoding);
    /// - anything else (other formats, rotated photos, oversized images) is converted to JPEG at
    ///   near-maximum quality, downsized only if the longest side exceeds `maxDimension`.
    static func normalized(_ data: Data, maxDimension: CGFloat = 3000) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }

        if let type = CGImageSourceGetType(source) as String?,
           type == "public.jpeg" || type == "public.png",
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
           let height = props[kCGImagePropertyPixelHeight] as? CGFloat,
           max(width, height) <= maxDimension,
           (props[kCGImagePropertyOrientation] as? Int ?? 1) == 1 {
            return data
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.97])
    }

    /// Pixel size of encoded image data, without decoding it.
    static func pixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = props[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        return CGSize(width: width, height: height)
    }
}
