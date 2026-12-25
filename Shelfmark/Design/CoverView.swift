import SwiftUI

/// The face of a library item: its real cover when there is one, and a typeset
/// page when Amazon would have shown a blank "DOC" tile.
struct CoverView: View {
    let item: LibraryItem

    static let aspect: CGFloat = 0.68

    var body: some View {
        Color.clear
            .aspectRatio(Self.aspect, contentMode: .fit)
            .overlay { face }
            .clipShape(.rect(cornerRadius: item.style == .book ? 4 : 2))
            .overlay {
                RoundedRectangle(cornerRadius: item.style == .book ? 4 : 2)
                    .strokeBorder(.black.opacity(0.12), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.18), radius: 5, x: 0, y: 3)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var face: some View {
        if let data = item.customCover, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if item.style == .book {
            if let url = item.coverURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        ClothCover(title: item.displayTitle, authors: item.authors)
                    }
                }
            } else {
                ClothCover(title: item.displayTitle, authors: item.authors)
            }
        } else {
            PageCover(title: item.displayTitle, authors: item.authors, kind: item.style)
        }
    }
}

/// A plain cloth-bound cover for books without artwork.
struct ClothCover: View {
    let title: String
    let authors: String

    private static let cloths: [UInt32] = [0x23395B, 0x6B2737, 0x2F5D50, 0x4A3F6B, 0x8A5A1F, 0x1F4E5F, 0x5B3A29, 0x3D4A3A]

    var body: some View {
        let cloth = Color(hex: Self.cloths[Int(title.stableHash % UInt64(Self.cloths.count))])
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                cloth
                LinearGradient(colors: [.black.opacity(0.28), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: w * 0.07)
                VStack(alignment: .leading, spacing: w * 0.05) {
                    Rectangle().fill(.white.opacity(0.55)).frame(width: w * 0.18, height: max(1, w * 0.012))
                    Text(title)
                        .font(.system(size: w * 0.104, weight: .semibold, design: .serif))
                        .lineSpacing(w * 0.01)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    Text(authors)
                        .font(.system(size: w * 0.075, weight: .medium))
                        .opacity(0.8)
                        .lineLimit(2)
                }
                .foregroundStyle(.white)
                .padding(.leading, w * 0.15)
                .padding(.trailing, w * 0.1)
                .padding(.vertical, w * 0.13)
            }
        }
    }
}

/// A typeset first page for documents. The layout follows the kind: a web
/// article, a two-column paper, or a filed PDF. The body text is greeked: it
/// stands for the text, it is not the text.
struct PageCover: View {
    let title: String
    let authors: String
    let kind: ItemKind

    @Environment(\.colorScheme) private var scheme

    private var paper: Color { scheme == .dark ? Color(hex: 0xE4E3DE) : Color(hex: 0xFCFBF8) }
    private var inkColor: Color { Color(hex: 0x1B1B1F) }

    private var tint: Color {
        let tints: [UInt32] = [0x2D5BD1, 0xC8423B, 0x1F8A8A, 0x7A3E8E, 0x4F7A3A, 0xB8730F]
        return Color(hex: tints[Int(title.stableHash % UInt64(tints.count))])
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                paper
                switch kind {
                case .paper: paperPage(w)
                case .pdf: pdfPage(w)
                default: articlePage(w)
                }
            }
        }
    }

    // MARK: Article

    private func articlePage(_ w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: w * 0.05) {
            HStack(spacing: w * 0.03) {
                Circle().fill(tint).frame(width: w * 0.055, height: w * 0.055)
                Text(authors.isEmpty ? "Saved article" : authors)
                    .font(.system(size: w * 0.058, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
            Text(title)
                .font(.system(size: w * 0.118, weight: .bold, design: .serif))
                .foregroundStyle(inkColor)
                .lineSpacing(w * 0.004)
                .minimumScaleFactor(0.55)
                .layoutPriority(1)
            Rectangle().fill(tint).frame(width: w * 0.16, height: max(1.5, w * 0.014))
            GreekedText(seed: title.stableHash, lineHeight: w * 0.022, gap: w * 0.036, color: inkColor.opacity(0.2))
        }
        .padding(w * 0.11)
    }

    // MARK: Paper

    private func paperPage(_ w: CGFloat) -> some View {
        VStack(spacing: w * 0.04) {
            Text(title)
                .font(.system(size: w * 0.092, weight: .semibold, design: .serif))
                .foregroundStyle(inkColor)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.55)
                .layoutPriority(1)
            if !authors.isEmpty {
                Text(authors)
                    .font(.system(size: w * 0.052, design: .serif))
                    .italic()
                    .foregroundStyle(inkColor.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            VStack(spacing: w * 0.022) {
                Text("Abstract")
                    .font(.system(size: w * 0.046, weight: .bold, design: .serif))
                    .foregroundStyle(inkColor.opacity(0.8))
                GreekedText(seed: title.stableHash, lineHeight: w * 0.016, gap: w * 0.026, color: inkColor.opacity(0.22), maxLines: 5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, w * 0.08)
            HStack(alignment: .top, spacing: w * 0.06) {
                GreekedText(seed: title.stableHash &+ 1, lineHeight: w * 0.016, gap: w * 0.026, color: inkColor.opacity(0.18))
                GreekedText(seed: title.stableHash &+ 2, lineHeight: w * 0.016, gap: w * 0.026, color: inkColor.opacity(0.18))
            }
        }
        .padding(.horizontal, w * 0.1)
        .padding(.top, w * 0.13)
        .padding(.bottom, w * 0.09)
    }

    // MARK: PDF

    private func pdfPage(_ w: CGFloat) -> some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: w * 0.05) {
                Text("PDF")
                    .font(.system(size: w * 0.06, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, w * 0.035)
                    .padding(.vertical, w * 0.015)
                    .background(tint, in: .rect(cornerRadius: w * 0.02))
                Text(title)
                    .font(.system(size: w * 0.1, weight: .semibold))
                    .foregroundStyle(inkColor)
                    .minimumScaleFactor(0.55)
                    .layoutPriority(1)
                if !authors.isEmpty {
                    Text(authors)
                        .font(.system(size: w * 0.055))
                        .foregroundStyle(inkColor.opacity(0.6))
                        .lineLimit(1)
                }
                GreekedText(seed: title.stableHash, lineHeight: w * 0.02, gap: w * 0.034, color: inkColor.opacity(0.2))
            }
            .padding(w * 0.11)
            .frame(maxWidth: .infinity, alignment: .leading)

            // Folded corner.
            Path { path in
                let size = w * 0.17
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: size, y: size))
                path.addLine(to: CGPoint(x: 0, y: size))
                path.closeSubpath()
            }
            .fill(inkColor.opacity(0.12))
            .frame(width: w * 0.17, height: w * 0.17)
        }
    }
}

/// Grey bars standing in for lines of body text, filling the height offered.
struct GreekedText: View {
    let seed: UInt64
    let lineHeight: CGFloat
    let gap: CGFloat
    let color: Color
    var maxLines: Int? = nil

    var body: some View {
        if let maxLines {
            VStack(alignment: .leading, spacing: gap) {
                ForEach(0..<maxLines, id: \.self) { index in
                    line(index, isLast: index == maxLines - 1)
                }
            }
        } else {
            GeometryReader { geo in
                let count = Self.lineCount(height: geo.size.height, lineHeight: lineHeight, gap: gap)
                VStack(alignment: .leading, spacing: gap) {
                    ForEach(0..<count, id: \.self) { index in
                        line(index, isLast: index == count - 1)
                    }
                }
            }
        }
    }

    /// How many lines fit. While a cover is being measured, for example for a
    /// long-press preview, its size can be zero or unbounded for a moment; that
    /// must give no lines, not a crash on converting the number.
    static func lineCount(height: CGFloat, lineHeight: CGFloat, gap: CGFloat) -> Int {
        let step = lineHeight + gap
        guard height.isFinite, step.isFinite, step > 0.5 else { return 0 }
        let fit = (height + gap) / step
        guard fit.isFinite else { return 0 }
        return min(200, max(0, Int(fit)))
    }

    private func line(_ index: Int, isLast: Bool) -> some View {
        // Every fifth line or so ends short, like the end of a paragraph.
        let roll = (seed >> UInt64(index % 48)) & 0x7
        let fraction: CGFloat = isLast ? 0.45 : (roll == 0 ? 0.55 : (roll == 1 ? 0.8 : 1))
        return Capsule()
            .fill(color)
            .frame(height: lineHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scaleEffect(x: fraction, anchor: .leading)
    }
}

/// Up to three covers fanned like a pile on a desk: the face of a collection.
struct StackView: View {
    let items: [LibraryItem]
    let ink: Ink

    var body: some View {
        let top = Array(items.prefix(3))
        ZStack {
            if top.isEmpty {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(ink.color.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .aspectRatio(CoverView.aspect, contentMode: .fit)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(ink.color)
                    }
                    .padding(.horizontal, 18)
            } else {
                ForEach(Array(top.enumerated().reversed()), id: \.element.asin) { index, item in
                    CoverView(item: item)
                        .rotationEffect(.degrees(Self.angles[index]))
                        .offset(x: Self.offsets[index])
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                }
            }
        }
    }

    private static let angles: [Double] = [0, 7, -8]
    private static let offsets: [CGFloat] = [0, 14, -14]
}
