#if DEBUG
import AppKit
import SwiftUI

// A game of chess that fills the screen, for the pictures of the README: a game that waits for one's move, as Claude likes them.
// Everything in it is drawn here. The pieces are those of Apple Symbols, a font that comes with macOS.

struct ChessGame: View {
    /// A place on the board: from 0 for the a-file on the left, and from 0 for the eighth rank, at the top.
    struct Square: Equatable {
        var column: Int
        var row: Int
    }

    /// How large the whole screen is in the picture. Its squares then lie on whole pixels, two to a point.
    static let size = CGSize(width: 400, height: 250)

    /// The move that is made: the knight goes from b8 to c6.
    static let moved = (from: Square(column: 1, row: 0), to: Square(column: 2, row: 2))

    /// After 1. Nf3 and the move above. Large letters are white, and small ones black. The middle is empty: there is room for
    /// the label beside the cursor.
    private static let board = [
        "r-bqkbnr",
        "pppppppp",
        "--n-----",
        "--------",
        "--------",
        "-----N--",
        "PPPPPPPP",
        "RNBQKB-R",
    ].map(Array.init)

    // MARK: Where things are

    private static let side: CGFloat = 27.5

    static func frame(_ square: Square) -> CGRect {
        CGRect(x: 14.5 + side * CGFloat(square.column), y: (size.height - side * 8) / 2 + side * CGFloat(square.row), width: side, height: side)
    }

    // MARK: Drawing

    private static let light = Color(red: 0.86, green: 0.89, blue: 0.98), dark = Color(red: 0.47, green: 0.55, blue: 0.83)
    private static let touched = Color(red: 0.36, green: 0.78, blue: 0.98)

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.27), Color(red: 0.07, green: 0.08, blue: 0.16)], startPoint: .top, endPoint: .bottom)
            ForEach(0..<64, id: \.self) { index in
                let square = Square(column: index % 8, row: index / 8), frame = Self.frame(square)
                ZStack {
                    Rectangle().fill((square.column + square.row).isMultiple(of: 2) ? Self.light : Self.dark)
                    if square == Self.moved.from || square == Self.moved.to { Rectangle().fill(Self.touched.opacity(0.42)) }
                    if let piece = ChessPiece(letter: Self.board[square.row][square.column]) { piece.padding(frame.width * 0.11) }
                }
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
            }
            // Whose turn it is, and the moves so far, beside the board.
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    ChessPiece(letter: "k").padding(2.5).frame(width: 19, height: 19).background(RoundedRectangle(cornerRadius: 4).fill(Self.light))
                    Text("Black to move").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.92))
                }
                Text("1.  Nf3").font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.5)).padding(.leading, 26)
            }
            .offset(x: Self.frame(Square(column: 8, row: 0)).minX + 15, y: Self.frame(Square(column: 0, row: 0)).minY + 4)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}

/// One of the pieces, as books on chess print them.
struct ChessPiece: View {
    private let lines: PieceShape
    private let inside: PieceShape
    private let isWhite: Bool

    /// `letter`: as chess writes them, a capital for white and a small one for black. Nil for an empty square.
    init?(letter: Character) {
        guard let kind = Array("kqrbnp").firstIndex(of: Character(letter.lowercased())), Self.outlines.count == 12 else { return nil }
        isWhite = letter.isUppercase
        let outline = Self.outlines[kind + (isWhite ? 0 : 6)]
        let all = Self.outlines.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
        lines = PieceShape(outline: Path(outline), reach: all.minY...all.maxY)
        inside = PieceShape(outline: Path(Self.filled(outline)), reach: all.minY...all.maxY)
    }

    /// Whether the font is there to draw them from.
    static var canBeDrawn: Bool { outlines.count == 12 }

    var body: some View {
        ZStack {
            inside.fill(isWhite ? Color.white : Color(red: 0.72, green: 0.76, blue: 0.93))
            lines.fill(Color(red: 0.11, green: 0.12, blue: 0.21))
        }
    }

    /// King, queen, rook, bishop, knight and pawn, in white and in black. From the font's file: macOS doesn't have to look for it.
    private static let outlines: [CGPath] = {
        let file = URL(fileURLWithPath: "/System/Library/Fonts/Apple Symbols.ttf")
        guard let plain = CGDataProvider(url: file as CFURL).flatMap(CGFont.init) else { return [] }
        let font = CTFontCreateWithGraphicsFont(plain, PieceShape.em, nil, nil)
        var letters = Array("\u{2654}\u{2655}\u{2656}\u{2657}\u{2658}\u{2659}\u{265A}\u{265B}\u{265C}\u{265D}\u{265E}\u{265F}".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: letters.count)
        guard CTFontGetGlyphsForCharacters(font, &letters, &glyphs, letters.count) else { return [] }
        return glyphs.compactMap { CTFontCreatePathForGlyph(font, $0, nil) }
    }()

    /// Everything within the lines, which have holes between them.
    private static func filled(_ outline: CGPath) -> CGPath {
        var parts: [CGMutablePath] = []
        outline.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                parts.append(CGMutablePath())
                parts.last?.move(to: points[0])
            case .addLineToPoint: parts.last?.addLine(to: points[0])
            case .addQuadCurveToPoint: parts.last?.addQuadCurve(to: points[1], control: points[0])
            case .addCurveToPoint: parts.last?.addCurve(to: points[2], control1: points[0], control2: points[1])
            case .closeSubpath: parts.last?.closeSubpath()
            @unknown default: break
            }
        }
        return parts.reduce(CGMutablePath() as CGPath) { $0.union($1) }
    }
}

/// An outline from a font, as large as the frame it is in: in the middle, and all of them on the same line.
private struct PieceShape: Shape {
    static let em: CGFloat = 100
    let outline: Path
    /// How far down and up the pieces reach in the font, all of them together: they stand on the same line.
    let reach: ClosedRange<CGFloat>

    func path(in frame: CGRect) -> Path {
        let scale = frame.height / (reach.upperBound - reach.lowerBound)
        return outline.applying(CGAffineTransform(translationX: frame.midX - outline.boundingRect.midX * scale, y: frame.maxY + reach.lowerBound * scale)
            .scaledBy(x: scale, y: -scale))
    }
}
#endif
