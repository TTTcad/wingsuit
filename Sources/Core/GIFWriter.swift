import Foundation

/// Writes an animated GIF that goes round and round, for the demo in the README (App/PicturesDemo.swift).
///
/// macOS can write GIFs too, with ImageIO. But it takes colours close to each other for the same one, and can't be
/// told which to use, so whatever changes colour softly falls apart into bands. Here, each frame gets the 255 colours
/// that suit it best. Where that isn't enough, what came out rough is gone over again in the frames that follow, with
/// new colours, so that every part soon looks as it should. A frame holds only the part of the picture that is drawn
/// anew, without what stays as it is in it, which keeps the file small.
struct GIFWriter {
    let width: Int
    let height: Int

    /// Some rows and columns of the picture.
    private struct Part {
        var x: Int, y: Int, width: Int, height: Int

        func joined(with other: Part?) -> Part {
            guard let other else { return self }
            let left = min(x, other.x), top = min(y, other.y)
            return Part(x: left, y: top, width: max(x + width, other.x + other.width) - left, height: max(y + height, other.y + other.height) - top)
        }
    }

    private struct Frame {
        var part: Part
        /// Its colours, 1 << `bits` of them, and the number that stands for a pixel left as it is.
        var table: [UInt8]
        var bits: Int
        var clear: UInt8?
        /// Compressed.
        var pixels: [UInt8]
        var seconds: Double
    }

    private var frames: [Frame] = []
    /// The last picture as it should be, to tell what has changed.
    private var last: [UInt32]
    /// Which of its pixels aren't close to that yet, and how many there are in each row.
    private var isRough: [Bool]
    private var roughInRow: [Int]
    /// The row that going over them again has got to.
    private var nextRow = 0

    /// How many rows are gone over again with each frame that comes.
    private static let band = 128
    /// A picture that stays for this long is gone over again as a whole, this many times, each after a moment.
    private static let stays = 0.2, rounds = 2, moment = 0.04

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        last = []
        isRough = [Bool](repeating: false, count: width * height)
        roughInRow = [Int](repeating: 0, count: height)
    }

    /// How many frames the file has: a picture that shows nothing new is part of the one before.
    var frameCount: Int { frames.count }
    var seconds: Double { frames.reduce(0) { $0 + $1.seconds } }

    // MARK: Frames

    /// Adds a picture that shows for `seconds`.
    /// - Parameter pixels: row by row from the top, four bytes in memory for each: red, green, blue and opacity. A GIF
    ///   knows no half-transparent pixels: one less than half there isn't drawn, and what was there before stays.
    mutating func add(_ pixels: [UInt32], seconds: Double) {
        precondition(pixels.count == width * height, "a picture of another size")
        if frames.isEmpty {
            draw(pixels, in: Part(x: 0, y: 0, width: width, height: height), seconds: seconds) { _ in true }
        } else {
            guard let changed = changedPart(pixels) else {
                frames[frames.count - 1].seconds += seconds
                return
            }
            // Along with what has changed, some rows of what came out rough before.
            let rows = nextBand(), last = self.last, isRough = self.isRough, width = self.width
            draw(pixels, in: changed.joined(with: roughPart(rows)), seconds: seconds) { place in
                pixels[place] != last[place] || isRough[place] && rows.contains(place / width)
            }
        }
        last = pixels
        guard seconds >= Self.stays else { return }
        for _ in 0..<Self.rounds {
            guard let part = roughPart(0..<height) else { return }
            let rest = frames[frames.count - 1].seconds - Self.moment
            frames[frames.count - 1].seconds = Self.moment
            let isRough = self.isRough
            draw(pixels, in: part, seconds: rest) { isRough[$0] }
        }
    }

    /// The next rows with something rough in them, from where the last ones ended, and from the top again after the end.
    private mutating func nextBand() -> Range<Int> {
        guard let first = (nextRow..<height).first(where: { roughInRow[$0] > 0 }) ?? (0..<nextRow).first(where: { roughInRow[$0] > 0 }) else { return 0..<0 }
        let rows = first..<min(first + Self.band, height)
        nextRow = rows.upperBound % height
        return rows
    }

    /// The smallest part with everything in some rows that came out rough. Nil if nothing did.
    private func roughPart(_ rows: Range<Int>) -> Part? {
        guard let top = rows.first(where: { roughInRow[$0] > 0 }), let bottom = rows.last(where: { roughInRow[$0] > 0 }) else { return nil }
        var left = width, right = -1
        for y in top...bottom where roughInRow[y] > 0 {
            left = min(left, (0..<left).first { isRough[y * width + $0] } ?? left)
            right = max(right, (right + 1..<width).last { isRough[y * width + $0] } ?? right)
        }
        return Part(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    /// The smallest part with everything that isn't as in the last picture. Nil if everything is.
    private func changedPart(_ pixels: [UInt32]) -> Part? {
        var left = width, right = -1, top = height, bottom = -1
        pixels.withUnsafeBufferPointer { new in
            last.withUnsafeBufferPointer { old in
                guard let new = new.baseAddress, let old = old.baseAddress else { return }
                for y in 0..<height {
                    let new = new + y * width, old = old + y * width
                    // Most rows are the same: those go quickly.
                    if memcmp(new, old, width * 4) == 0 { continue }
                    top = min(top, y)
                    bottom = y
                    var x = 0
                    while x < left, new[x] == old[x] { x += 1 }
                    left = min(left, x)
                    x = width - 1
                    while x > right, new[x] == old[x] { x -= 1 }
                    right = max(right, x)
                }
            }
        }
        return bottom < 0 ? nil : Part(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    /// Adds a frame with the pixels of a part that `isWanted` says yes to, given their places in the picture.
    private mutating func draw(_ pixels: [UInt32], in part: Part, seconds: Double, _ isWanted: (Int) -> Bool) {
        // Opacity 255 for a pixel to draw, and 0 for one to leave as it is.
        var drawn = [UInt32](repeating: 0, count: part.width * part.height)
        var leavesSome = false
        for row in 0..<part.height {
            for column in 0..<part.width {
                let place = (part.y + row) * width + part.x + column
                if pixels[place] >> 24 >= 128, isWanted(place) {
                    drawn[row * part.width + column] = pixels[place] | 0xFF00_0000
                } else {
                    leavesSome = true
                }
            }
        }

        let colors = GIFColors(drawn)
        let count = colors.table.count + (leavesSome ? 1 : 0)
        let clear = leavesSome ? UInt8(count - 1) : nil
        var bits = 1
        while 1 << bits < count { bits += 1 }
        var numbers = [UInt8](repeating: clear ?? 0, count: drawn.count)
        var color: UInt32 = 0, choice = GIFColors.Choice(number: 0, isRough: false)
        for row in 0..<part.height {
            for column in 0..<part.width where drawn[row * part.width + column] != 0 {
                let index = row * part.width + column, place = (part.y + row) * width + part.x + column
                if drawn[index] != color {
                    color = drawn[index]
                    choice = colors.choices[color] ?? choice
                }
                numbers[index] = choice.number
                if choice.isRough != isRough[place] {
                    isRough[place] = choice.isRough
                    roughInRow[part.y + row] += choice.isRough ? 1 : -1
                }
            }
        }
        var table = [UInt8](repeating: 0, count: 3 << bits)
        for (index, color) in colors.table.enumerated() {
            for byte in 0..<3 { table[index * 3 + byte] = UInt8(color >> (8 * UInt32(byte)) & 0xFF) }
        }
        frames.append(Frame(part: part, table: table, bits: bits, clear: clear, pixels: Self.compress(numbers, bits: max(bits, 2)), seconds: seconds))
    }

    // MARK: The file

    func file() -> Data {
        func short(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)] }
        // No colours for the file as a whole: each frame has its own.
        var bytes = [UInt8]("GIF89a".utf8) + short(width) + short(height) + [0x70, 0, 0]
        // Round and round, for ever.
        bytes += [0x21, 0xFF, 11] + [UInt8]("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]
        var start = 0.0
        for frame in frames {
            // In hundredths of a second, from the start each time, so that rounding doesn't add up. Browsers take
            // less than two for a mistake, and show such a frame for ten.
            let end = start + frame.seconds
            let ticks = Int((end * 100).rounded()) - Int((start * 100).rounded())
            start = end
            // What has been drawn stays where the next frame draws nothing.
            bytes += [0x21, 0xF9, 4, 1 << 2 | (frame.clear == nil ? 0 : 1)] + short(min(max(ticks, 2), 0xFFFF)) + [frame.clear ?? 0, 0]
            let part = frame.part
            bytes += [0x2C] + short(part.x) + short(part.y) + short(part.width) + short(part.height) + [0x80 | UInt8(frame.bits - 1)]
            bytes += frame.table
            bytes.append(UInt8(max(frame.bits, 2)))
            for from in stride(from: 0, to: frame.pixels.count, by: 255) {
                let block = frame.pixels[from..<min(from + 255, frame.pixels.count)]
                bytes.append(UInt8(block.count))
                bytes += block
            }
            bytes.append(0)
        }
        bytes.append(0x3B)
        return Data(bytes)
    }

    /// GIF's own compression, LZW: a number for every run of pixels seen before, one bit longer each time the numbers run out.
    private static func compress(_ numbers: [UInt8], bits: Int) -> [UInt8] {
        let clear = 1 << bits, end = clear + 1
        var output: [UInt8] = []
        var held: UInt32 = 0, heldBits: UInt32 = 0
        var size = bits + 1, next = end + 1
        func put(_ code: Int) {
            held |= UInt32(code) << heldBits
            heldBits += UInt32(size)
            while heldBits >= 8 {
                output.append(UInt8(held & 0xFF))
                held >>= 8
                heldBits -= 8
            }
        }
        // For a run already known and the pixel after it, the number of the two together; 0 for none yet.
        let known = UnsafeMutablePointer<UInt16>.allocate(capacity: 4096 * 256)
        known.initialize(repeating: 0, count: 4096 * 256)
        defer { known.deallocate() }

        put(clear)
        var run = Int(numbers[0])
        for index in 1..<max(numbers.count, 1) {
            let pixel = Int(numbers[index]), place = run << 8 | pixel
            if known[place] != 0 {
                run = Int(known[place])
                continue
            }
            put(run)
            if next < 4096 {
                known[place] = UInt16(next)
                if next == 1 << size { size += 1 }
                next += 1
            } else {
                // Full: everything is forgotten.
                put(clear)
                known.update(repeating: 0, count: 4096 * 256)
                size = bits + 1
                next = end + 1
            }
            run = pixel
        }
        put(run)
        put(end)
        if heldBits > 0 { output.append(UInt8(held & 0xFF)) }
        return output
    }
}

/// The colours of one frame, 255 at most, and which of them stands for each colour of the picture.
struct GIFColors {
    static let most = 255

    /// Red in the lowest byte, then green, then blue.
    private(set) var table: [UInt32] = []

    /// What stands for a colour of the picture: the number of the closest in the table, and whether that isn't close enough.
    struct Choice {
        var number: UInt8
        var isRough: Bool
    }
    /// For each colour of the picture, with its opacity in the highest byte.
    private(set) var choices: [UInt32: Choice] = [:]

    /// A colour as a place in space, so that the distance between two is about how different they look.
    private typealias Place = SIMD3<Float>
    private static let axes = Place(0.55, 0.77, 0.33)

    private static func place(_ color: UInt32) -> Place {
        Place(Float(color & 0xFF), Float(color >> 8 & 0xFF), Float(color >> 16 & 0xFF)) * axes
    }

    private static func color(_ place: Place) -> UInt32 {
        let levels = (place / axes).rounded(.toNearestOrAwayFromZero).clamped(lowerBound: Place(repeating: 0), upperBound: Place(repeating: 255))
        return UInt32(levels.x) | UInt32(levels.y) << 8 | UInt32(levels.z) << 16
    }

    private static func square(_ way: Place) -> Float { (way * way).sum() }

    /// The square of how far a colour may be from the closest in the table: less than anyone sees.
    private static let nearEnough: Float = 1.4 * 1.4

    /// - Parameter pixels: only those with an opacity of 255 count.
    init(_ pixels: [UInt32]) {
        var counts: [UInt32: Int] = [:]
        var color: UInt32 = 0, count = 0
        for pixel in pixels {
            if pixel != color {
                if count > 0, color >> 24 == 255 { counts[color, default: 0] += count }
                color = pixel
                count = 0
            }
            count += 1
        }
        if count > 0, color >> 24 == 255 { counts[color, default: 0] += count }

        // In the same order every time, so that the same pictures make the same file.
        let all = counts.keys.sorted()
        if all.count <= Self.most {
            table = all.map { $0 & 0xFFFFFF }
            for (index, color) in all.enumerated() { choices[color] = Choice(number: UInt8(index), isRough: false) }
            return
        }

        let places = all.map(Self.place)
        // A large area counts for more than a small one, but not so much that small ones get no colours of their own.
        let weights = all.map { Float(counts[$0] ?? 1).squareRoot() }
        var centers = Self.split(places, weights)
        for _ in 0..<3 { centers = Self.settled(centers, places, weights) }
        table = Self.keepingCommonOnes(centers, all, places, counts)

        let search = Nearest(table.map(Self.place))
        for (index, color) in all.enumerated() {
            let closest = search.index(of: places[index])
            choices[color] = Choice(number: UInt8(closest), isRough: Self.square(places[index] - search.places[closest]) > Self.nearEnough)
        }
    }

    /// Cuts all the colours into groups, each time the one with the most difference in it, where its middle is.
    private static func split(_ places: [Place], _ weights: [Float]) -> [Place] {
        struct Group {
            var members: [Int]
            var middle: Place
            var spread: Place
        }
        func group(_ members: [Int]) -> Group {
            var weight: Float = 0, sum = Place(repeating: 0), squares = Place(repeating: 0)
            for index in members {
                weight += weights[index]
                sum += places[index] * weights[index]
            }
            let middle = sum / max(weight, 1e-6)
            for index in members {
                let away = places[index] - middle
                squares += away * away * weights[index]
            }
            return Group(members: members, middle: middle, spread: squares)
        }
        var groups = [group(Array(places.indices))]
        while groups.count < most {
            guard let widest = groups.indices.max(by: { groups[$0].spread.max() < groups[$1].spread.max() }),
                  groups[widest].spread.max() > 0 else { break }
            let old = groups[widest]
            let axis = old.spread.x >= old.spread.y && old.spread.x >= old.spread.z ? 0 : old.spread.y >= old.spread.z ? 1 : 2
            let low = old.members.filter { places[$0][axis] <= old.middle[axis] }
            let high = old.members.filter { places[$0][axis] > old.middle[axis] }
            guard !low.isEmpty, !high.isEmpty else {
                // Too close together to be told apart.
                groups[widest].spread = Place(repeating: 0)
                continue
            }
            groups[widest] = group(low)
            groups.append(group(high))
        }
        return groups.map(\.middle)
    }

    /// Each centre moved to the middle of the colours it is closest to.
    private static func settled(_ centers: [Place], _ places: [Place], _ weights: [Float]) -> [Place] {
        let search = Nearest(centers)
        var sums = [Place](repeating: Place(repeating: 0), count: centers.count), totals = [Float](repeating: 0, count: centers.count)
        for (index, place) in places.enumerated() {
            let center = search.index(of: place)
            sums[center] += place * weights[index]
            totals[center] += weights[index]
        }
        return centers.indices.map { totals[$0] > 0 ? sums[$0] / totals[$0] : centers[$0] }
    }

    /// The centres as colours. Where much of what one stands for is of a single colour, such as the background of a window,
    /// it is that very colour, so that a plain area stays plain.
    private static func keepingCommonOnes(_ centers: [Place], _ all: [UInt32], _ places: [Place], _ counts: [UInt32: Int]) -> [UInt32] {
        let search = Nearest(centers)
        var totals = [Int](repeating: 0, count: centers.count), most = totals
        var common = [UInt32](repeating: 0, count: centers.count)
        for (index, color) in all.enumerated() {
            let center = search.index(of: places[index]), count = counts[color] ?? 0
            totals[center] += count
            if count > most[center] {
                most[center] = count
                common[center] = color & 0xFFFFFF
            }
        }
        return centers.indices.map { most[$0] * 5 >= totals[$0] * 2 && most[$0] > 0 ? common[$0] : color(centers[$0]) }
    }

    /// Finds the closest of a few hundred places without looking at each: they are in order along one axis.
    private struct Nearest {
        let places: [Place]
        private let order: [Int]
        private let sorted: [Place]

        init(_ places: [Place]) {
            self.places = places
            order = places.indices.sorted { places[$0].y != places[$1].y ? places[$0].y < places[$1].y : $0 < $1 }
            sorted = order.map { places[$0] }
        }

        func index(of place: Place) -> Int {
            var low = 0, high = sorted.count
            while low < high {
                let middle = (low + high) / 2
                if sorted[middle].y < place.y { low = middle + 1 } else { high = middle }
            }
            // From there up and down, for as long as this axis alone doesn't make a place too far away.
            var best = Float.infinity, found = 0
            var up = low, down = low - 1
            while up < sorted.count || down >= 0 {
                if up < sorted.count {
                    let away = sorted[up] - place
                    if away.y * away.y >= best { up = sorted.count } else {
                        let distance = GIFColors.square(away)
                        if distance < best { (best, found) = (distance, up) }
                        up += 1
                    }
                }
                if down >= 0 {
                    let away = sorted[down] - place
                    if away.y * away.y >= best { down = -1 } else {
                        let distance = GIFColors.square(away)
                        if distance < best { (best, found) = (distance, down) }
                        down -= 1
                    }
                }
            }
            return order[found]
        }
    }
}
