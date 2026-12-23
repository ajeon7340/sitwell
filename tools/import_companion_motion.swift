import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Run from Sitwell: swift tools/import_companion_motion.swift otter-sheet.png fox-sheet.png turtle-sheet.png
// Each 3×3 sheet supplies separate posture and sleep drawings. Match their landmarks
// before combining the art, and reuse the idle drawing for the breathing loop.
let width = 480
let height = 432
let stride = width * 4
let baseline = 422.0
let pivot = 278.0
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

struct Point {
    var x: Double
    var y: Double
}

struct Pose {
    var pixels: [UInt8]
    let landmarks: [Point]
}

func readSheet(_ path: String) -> CGImage {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let source = CGImageSourceCreateWithURL(url, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == 1254, image.height == 1254, image.alphaInfo != .none else {
        fatalError("Expected the transparent 1254×1254 source sheet: \(path)")
    }
    return image
}

func rasterize(_ image: CGImage, in rect: CGRect, width: Int, height: Int) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    pixels.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: colorSpace, bitmapInfo: bitmapInfo)!
        context.interpolationQuality = .high
        context.draw(image, in: rect)
    }
    return pixels
}

func clean(_ pixels: inout [UInt8]) {
    // Keep the connected character and one antialias ring. Isolated matte specks
    // in the source sheet must never affect placement or show up on darker cards.
    var visited = [Bool](repeating: false, count: width * height)
    var largest: [Int] = []
    func neighbors(of p: Int) -> [Int] {
        let x = p % width
        let y = p / width
        return [x > 0 ? p - 1 : p, x + 1 < width ? p + 1 : p,
                y > 0 ? p - width : p, y + 1 < height ? p + width : p]
    }
    for p in visited.indices where !visited[p] && pixels[p * 4 + 3] >= 32 {
        var component = [p]
        visited[p] = true
        var index = 0
        while index < component.count {
            for q in neighbors(of: component[index]) where !visited[q] && pixels[q * 4 + 3] >= 32 {
                visited[q] = true
                component.append(q)
            }
            index += 1
        }
        if component.count > largest.count { largest = component }
    }
    precondition(largest.count > 9_000, "Expected a complete connected character silhouette")
    var retained = [Bool](repeating: false, count: width * height)
    for p in largest {
        for q in neighbors(of: p) { retained[q] = true }
        retained[p] = true
    }
    for p in retained.indices where !retained[p] {
        for channel in 0..<4 { pixels[p * 4 + channel] = 0 }
    }
}

func extract(_ sheet: CGImage, cell: Int, anchor: [Int], marks: [[Int]], scale: Double) -> Pose {
    let x = cell % 3 * 418
    let y = cell / 3 * 418
    let image = sheet.cropping(to: CGRect(x: x, y: y, width: 418, height: 418))!
    let dx = pivot + Double(x - anchor[0]) * scale
    let dy = baseline + Double(y - anchor[1]) * scale
    var pixels = rasterize(image, in: CGRect(x: dx, y: Double(height) - dy - 418 * scale,
                                           width: 418 * scale, height: 418 * scale),
                           width: width, height: height)
    clean(&pixels)
    let contact = (0..<height).reversed().first { row in
        let start = row * stride + 3
        return Swift.stride(from: start, to: start + stride, by: 4)
            .lazy.filter { pixels[$0] >= 192 }.prefix(8).count == 8
    }!
    let shift = Int(baseline) - contact
    if shift != 0 {
        var aligned = [UInt8](repeating: 0, count: pixels.count)
        for row in 0..<height where (0..<height).contains(row - shift) {
            let from = (row - shift) * stride
            let to = row * stride
            aligned[to..<(to + stride)] = pixels[from..<(from + stride)]
        }
        pixels = aligned
    }
    let landmarks = marks.map {
        Point(x: pivot + Double($0[0] - anchor[0]) * scale,
              y: baseline + Double($0[1] - anchor[1]) * scale + Double(shift))
    }
    return Pose(pixels: pixels, landmarks: landmarks)
}

// The illustration keeps the same eyes and muzzle as the head tilts. Transform
// that region as one piece so different landmark fits cannot split facial features.
struct FaceRegistration {
    let targetCenter: Point
    let sourceCenter: Point
    let scale: Double
    let rotation: Double
    let eyeSpan: Double

    init(target: [Point], source: [Point]) {
        let near = target[8], far = target[9]
        let sourceNear = source[8], sourceFar = source[9]
        targetCenter = Point(x: (near.x + far.x) / 2, y: (near.y + far.y) / 2)
        sourceCenter = Point(x: (sourceNear.x + sourceFar.x) / 2, y: (sourceNear.y + sourceFar.y) / 2)
        let x = far.x - near.x, y = far.y - near.y
        let u = sourceFar.x - sourceNear.x, v = sourceFar.y - sourceNear.y
        let squared = x * x + y * y
        eyeSpan = sqrt(squared)
        scale = (x * u + y * v) / squared
        rotation = (x * v - y * u) / squared
    }

    func attach(to body: Point, at x: Double, _ y: Double) -> Point {
        let u = x - targetCenter.x, v = y - targetCenter.y
        let horizontal = u / (eyeSpan * 1.65)
        let vertical = (v + 0.15 * eyeSpan) / (eyeSpan * 1.2)
        let distance = horizontal * horizontal + vertical * vertical
        let t = min(1, max(0, (1 - distance) / 0.65))
        let weight = t * t * (3 - 2 * t)
        let faceX = sourceCenter.x + u * scale - v * rotation
        let faceY = sourceCenter.y + u * rotation + v * scale
        return Point(x: body.x + (faceX - body.x) * weight,
                     y: body.y + (faceY - body.y) * weight)
    }
}

struct Registration {
    let target: [Point]
    let source: [Point]
    let face: FaceRegistration

    init(target: [Point], source: [Point]) {
        // Pin the floor even when the front paws move with the body.
        let floor = [Point(x: pivot - 50, y: baseline), Point(x: pivot + 50, y: baseline)]
        self.target = target + floor
        self.source = source + floor
        face = FaceRegistration(target: target, source: source)
    }

    func sourcePoint(at x: Double, _ y: Double) -> Point {
        // Fit local translation, rotation and uniform scale to keep the eyes,
        // ears and outline together as the head turns.
        var total = 0.0
        var tx = 0.0, ty = 0.0, sx = 0.0, sy = 0.0
        var spread = 0.0, dot = 0.0, cross = 0.0
        for i in target.indices {
            let u = target[i].x - x
            let v = target[i].y - y
            let distance = u * u + v * v + 48
            let weight = 1 / (distance * distance)
            let a = source[i].x - x
            let b = source[i].y - y
            total += weight
            tx += weight * u; ty += weight * v
            sx += weight * a; sy += weight * b
            spread += weight * (u * u + v * v)
            dot += weight * (u * a + v * b)
            cross += weight * (u * b - v * a)
        }
        tx /= total; ty /= total
        sx /= total; sy /= total
        let variance = max(1, spread / total - tx * tx - ty * ty)
        let scale = (dot / total - tx * sx - ty * sy) / variance
        let rotation = (cross / total - tx * sy + ty * sx) / variance
        let body = Point(x: x + sx - scale * tx + rotation * ty,
                         y: y + sy - rotation * tx - scale * ty)
        return face.attach(to: body, at: x, y)
    }
}

struct DetailOffsets {
    static let spacing = 12
    static let columns = width / spacing + 1
    static let rows = height / spacing + 1
    let values: [Point]

    init(_ a: Pose, _ b: Pose) {
        let midpoint = zip(a.landmarks, b.landmarks).map {
            Point(x: ($0.x + $1.x) / 2, y: ($0.y + $1.y) / 2)
        }
        func luminance(_ pose: Pose) -> [Double] {
            let map = Registration(target: midpoint, source: pose.landmarks)
            return (0..<(width * height)).map { i in
                let p = map.sourcePoint(at: Double(i % width), Double(i / width))
                return sample(pose.pixels, p.x, p.y, 1) + sample(pose.pixels, p.x, p.y, 3)
            }
        }
        let first = luminance(a)
        let second = luminance(b)
        let spacing = Self.spacing
        let columns = Self.columns
        let rows = Self.rows
        var offsets = [Point](repeating: Point(x: 0, y: 0), count: columns * rows)
        for row in 3..<(rows - 3) {
            for column in 3..<(columns - 3) {
                let x = column * spacing
                let y = row * spacing
                let center = y * width + x
                let initial = abs(first[center] - second[center])
                let surround = [center - 4, center + 4, center - width * 4, center + width * 4]
                let contrast = surround.reduce(0.0) {
                    $0 + abs(first[center] - first[$1]) + abs(second[center] - second[$1])
                }
                guard initial + contrast > 20 else { continue }
                func cost(_ dx: Int, _ dy: Int) -> Double {
                    let separation = dy * width + dx
                    var error = Double(dx * dx + dy * dy) * 1.6
                    for v in strideRange {
                        for u in strideRange {
                            let i = center + v * width + u
                            let difference = abs(first[i - separation] - second[i + separation])
                            error += min(difference, 90)
                        }
                    }
                    return error
                }
                let unchanged = cost(0, 0)
                var best = unchanged
                var bx = 0, by = 0
                for dy in searchRange {
                    for dx in searchRange {
                        let error = cost(dx, dy)
                        if error < best { best = error; bx = dx; by = dy }
                    }
                }
                let coarseX = bx, coarseY = by
                for dy in (coarseY - 2)...(coarseY + 2) {
                    for dx in (coarseX - 2)...(coarseX + 2) {
                        let error = cost(dx, dy)
                        if error < best { best = error; bx = dx; by = dy }
                    }
                }
                let confidence = min(1, max(0, (unchanged - best - 45) / 180))
                let ground = min(1, max(0, (baseline - Double(y) - 8) / 20))
                offsets[row * columns + column] = Point(x: Double(bx) * confidence * ground,
                                                        y: Double(by) * confidence * ground)
            }
        }
        // Diffuse only coherent refinements. Isolated matches can confuse a
        // whisker with a paw line and must not tear the illustration.
        values = offsets.indices.map { i in
            let row = i / columns
            let column = i % columns
            guard row > 1, column > 1, row < rows - 2, column < columns - 2 else { return offsets[i] }
            var x = 0.0, y = 0.0
            for dy in -2...2 {
                for dx in -2...2 {
                    let weight = Double((3 - abs(dx)) * (3 - abs(dy))) / 81
                    let offset = offsets[i + dy * columns + dx]
                    x += offset.x * weight
                    y += offset.y * weight
                }
            }
            return Point(x: x, y: y)
        }
    }

    func offset(at x: Double, _ y: Double) -> Point {
        let u = x / Double(Self.spacing)
        let v = y / Double(Self.spacing)
        let column = Int(u)
        let row = Int(v)
        guard column >= 0, row >= 0, column + 1 < Self.columns, row + 1 < Self.rows else {
            return Point(x: 0, y: 0)
        }
        let tx = u - Double(column)
        let ty = v - Double(row)
        let i = row * Self.columns + column
        func interpolate(_ axis: KeyPath<Point, Double>) -> Double {
            let top = values[i][keyPath: axis] * (1 - tx) + values[i + 1][keyPath: axis] * tx
            let bottom = values[i + Self.columns][keyPath: axis] * (1 - tx)
                + values[i + Self.columns + 1][keyPath: axis] * tx
            return top * (1 - ty) + bottom * ty
        }
        return Point(x: interpolate(\.x), y: interpolate(\.y))
    }
}

let strideRange = [-6, -3, 0, 3, 6]
let searchRange = [-12, -8, -4, 0, 4, 8, 12]

func softColors(_ pixels: [UInt8]) -> [UInt8] {
    // Blur only the colors used in the dissolve. Sharp outlines come from
    // one registered pose at a time, so mismatched linework cannot double.
    let radius = 7
    func pass(_ input: [UInt8], lines: Int, length: Int, step: Int, nextLine: Int) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: input.count)
        for line in 0..<lines {
            for channel in 0..<4 {
                let start = line * nextLine + channel
                var sum = (0..<radius).reduce(0) { $0 + Int(input[start + $1 * step]) }
                for x in 0..<length {
                    if x + radius < length { sum += Int(input[start + (x + radius) * step]) }
                    if x > radius { sum -= Int(input[start + (x - radius - 1) * step]) }
                    output[start + x * step] = UInt8(sum / (2 * radius + 1))
                }
            }
        }
        return output
    }
    let horizontal = pass(pixels, lines: height, length: width, step: 4, nextLine: stride)
    return pass(horizontal, lines: width, length: height, step: stride, nextLine: 4)
}

func interpolate(_ a: Pose, _ b: Pose, onto landmarks: [Point], at t: Double, details: DetailOffsets,
                 softA: [UInt8], softB: [UInt8]) -> Pose {
    let first = Registration(target: landmarks, source: a.landmarks)
    let last = Registration(target: landmarks, source: b.landmarks)
    let edgeContrast = 1 + 9 * t * (1 - t)
    let detailMix = min(1, max(0, (t - 0.38) / 0.24))
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let xx = Double(x)
            let yy = Double(y)
            let detail = details.offset(at: xx, yy)
            let pa = first.sourcePoint(at: xx - detail.x * 2 * t, yy - detail.y * 2 * t)
            let pb = last.sourcePoint(at: xx + detail.x * 2 * (1 - t), yy + detail.y * 2 * (1 - t))
            let p = y * stride + x * 4
            let alphaA = sample(a.pixels, pa.x, pa.y, 3)
            let alphaB = sample(b.pixels, pb.x, pb.y, 3)
            let mixedAlpha = alphaA * (1 - t) + alphaB * t
            guard mixedAlpha > 0 else { continue }
            // Preserve opaque regions and suppress translucent outlines around
            // a moving paw or tail when only one source covers the pixel.
            let alpha = 255 * pow(mixedAlpha / 255, edgeContrast)
            pixels[p + 3] = UInt8(clamping: Int(alpha.rounded()))
            for channel in 0..<3 {
                let colorA = sample(a.pixels, pa.x, pa.y, channel)
                let colorB = sample(b.pixels, pb.x, pb.y, channel)
                let ordinary = colorA * (1 - t) + colorB * t
                let lowA = sample(softA, pa.x, pa.y, channel)
                let lowB = sample(softB, pb.x, pb.y, channel)
                let color = lowA * (1 - t) + lowB * t
                let detail = (colorA - lowA) * (1 - detailMix) + (colorB - lowB) * detailMix
                // Use the ordinary premultiplied blend at transparent edges.
                let interior = min(1, max(0, (min(alphaA, alphaB) - 180) / 60))
                let v = ordinary + (color + detail - ordinary) * interior
                pixels[p + channel] = UInt8(clamping: Int((min(mixedAlpha, v) * alpha / mixedAlpha).rounded()))
            }
        }
    }
    return Pose(pixels: pixels, landmarks: landmarks)
}

func sample(_ pixels: [UInt8], _ x: Double, _ y: Double, _ channel: Int) -> Double {
    guard x >= 0, y >= 0, x < Double(width - 1), y < Double(height - 1) else { return 0 }
    let ix = Int(x)
    let iy = Int(y)
    let tx = x - Double(ix)
    let ty = y - Double(iy)
    let i = iy * stride + ix * 4 + channel
    let top = Double(pixels[i]) * (1 - tx) + Double(pixels[i + 4]) * tx
    let bottom = Double(pixels[i + stride]) * (1 - tx) + Double(pixels[i + stride + 4]) * tx
    return top * (1 - ty) + bottom * ty
}

func deform(_ drawing: Pose, onto landmarks: [Point]) -> Pose {
    let map = Registration(target: landmarks, source: drawing.landmarks)
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            // Blend the deformation down to zero at the ground contact.
            let motion = min(1, max(0, (baseline - Double(y) - 14) / 32))
            let p = map.sourcePoint(at: Double(x), Double(y))
            let sx = Double(x) + (p.x - Double(x)) * motion
            let sy = Double(y) + (p.y - Double(y)) * motion
            let offset = y * stride + x * 4
            for channel in 0..<4 {
                pixels[offset + channel] = UInt8(clamping: Int(sample(drawing.pixels, sx, sy, channel).rounded()))
            }
        }
    }
    return Pose(pixels: pixels, landmarks: landmarks)
}

func sequence(_ keys: [(Int, Pose)], count: Int, easeEndpoints: Bool = false,
              singleDrawing: Pose? = nil) -> [Pose] {
    precondition(keys.first?.0 == 0 && keys.last?.0 == count - 1)
    func coordinate(_ key: Int, _ index: Int, _ axis: KeyPath<Point, Double>) -> Double {
        keys[key].1.landmarks[index][keyPath: axis]
    }
    func slope(_ key: Int, _ index: Int, _ axis: KeyPath<Point, Double>) -> Double {
        let before = max(0, key - 1)
        let after = min(keys.count - 1, key + 1)
        let center = coordinate(key, index, axis)
        if key == before {
            return easeEndpoints ? 0 : (coordinate(after, index, axis) - center) / Double(keys[after].0 - keys[key].0)
        }
        if key == after {
            return easeEndpoints ? 0 : (center - coordinate(before, index, axis)) / Double(keys[key].0 - keys[before].0)
        }
        let left = (center - coordinate(before, index, axis)) / Double(keys[key].0 - keys[before].0)
        let right = (coordinate(after, index, axis) - center) / Double(keys[after].0 - keys[key].0)
        // Monotone cubic: keep momentum through each drawing without overshooting a
        // landmark that changes direction, which would look like a bounce.
        return left * right > 0 ? 2 * left * right / (left + right) : 0
    }
    let colors = singleDrawing == nil ? keys.map { softColors($0.1.pixels) } : []
    let details = singleDrawing == nil ? zip(keys, keys.dropFirst()).map { DetailOffsets($0.1, $1.1) } : []
    return (0..<count).map { frame in
        let upper = keys.firstIndex { $0.0 >= frame }!
        if keys[upper].0 == frame {
            let key = keys[upper].1
            if let singleDrawing, frame > 0 { return deform(singleDrawing, onto: key.landmarks) }
            return key
        }
        let (fromFrame, from) = keys[upper - 1]
        let (toFrame, to) = keys[upper]
        let span = Double(toFrame - fromFrame)
        let t = Double(frame - fromFrame) / span
        let t2 = t * t
        let t3 = t2 * t
        func path(_ index: Int, _ axis: KeyPath<Point, Double>) -> Double {
            let start = coordinate(upper - 1, index, axis)
            let end = coordinate(upper, index, axis)
            return (2 * t3 - 3 * t2 + 1) * start
                + (t3 - 2 * t2 + t) * span * slope(upper - 1, index, axis)
                + (3 * t2 - 2 * t3) * end
                + (t3 - t2) * span * slope(upper, index, axis)
        }
        let landmarks = from.landmarks.indices.map { Point(x: path($0, \.x), y: path($0, \.y)) }
        if let singleDrawing { return deform(singleDrawing, onto: landmarks) }
        return interpolate(from, to, onto: landmarks, at: t2 * (3 - 2 * t), details: details[upper - 1],
                           softA: colors[upper - 1], softB: colors[upper])
    }
}

func writeImage(_ name: String, pixels: [UInt8], width: Int, height: Int, catalog: String) throws {
    let folder = URL(fileURLWithPath: "Resources/\(catalog).xcassets/\(name).imageset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                        bytesPerRow: width * 4, space: colorSpace,
                        bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider,
                        decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    let file = folder.appendingPathComponent("\(name).png")
    let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write \(file.path)") }
    let contents = """
    {
      "images" : [{ "filename" : "\(name).png", "idiom" : "universal" }],
      "info" : { "author" : "xcode", "version" : 1 }
    }
    """
    try (contents + "\n").write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

// Foot pivot followed by left/right ear, nose, chest, shoulder, hip, tail and front paw.
let otterAnchors = [[267, 382], [677, 382], [1086, 382], [250, 798], [657, 799], [1071, 799],
                    [239, 1172], [644, 1171], [1052, 1170]]
let otterMarks = [
    [[185, 62], [329, 70], [297, 134], [266, 286], [208, 195], [213, 340], [60, 359], [307, 365]],
    [[591, 63], [734, 70], [701, 134], [672, 286], [615, 196], [622, 340], [467, 359], [714, 365]],
    [[1001, 61], [1147, 65], [1111, 134], [1082, 284], [1029, 193], [1030, 340], [878, 357], [1125, 365]],
    [[196, 478], [337, 496], [303, 560], [258, 709], [211, 608], [196, 758], [55, 776], [293, 782]],
    [[622, 493], [767, 519], [725, 585], [658, 716], [613, 629], [606, 759], [458, 776], [710, 783]],
    [[1053, 536], [1192, 572], [1158, 629], [1072, 730], [1017, 651], [1018, 760], [862, 775], [1105, 781]],
    [[241, 1053], [371, 1057], [348, 1120], [308, 1142], [209, 1108], [149, 1131], [34, 1145], [349, 1154]],
    [[640, 1010], [775, 1017], [742, 1088], [693, 1129], [616, 1080], [560, 1120], [447, 1146], [738, 1150]],
    [[1048, 994], [1198, 1002], [1162, 1059], [1099, 1116], [1028, 1058], [971, 1115], [853, 1144], [1129, 1145]],
]
let foxAnchors = [[259, 401], [664, 401], [1083, 400], [258, 819], [655, 820], [1064, 819],
                  [235, 1210], [631, 1209], [1032, 1210]]
let foxMarks = [
    [[177, 55], [306, 53], [289, 155], [277, 319], [208, 233], [211, 352], [64, 354], [300, 385]],
    [[578, 54], [704, 51], [686, 155], [682, 318], [611, 233], [614, 352], [461, 354], [700, 385]],
    [[980, 52], [1117, 51], [1102, 148], [1099, 319], [1030, 230], [1029, 352], [879, 352], [1120, 383]],
    [[182, 480], [310, 479], [302, 573], [279, 733], [206, 654], [206, 769], [62, 776], [296, 802]],
    [[607, 491], [746, 494], [727, 610], [658, 741], [596, 668], [608, 778], [456, 775], [693, 805]],
    [[1053, 536], [1182, 533], [1162, 648], [1068, 754], [996, 684], [1007, 780], [863, 776], [1100, 803]],
    [[236, 1050], [363, 1051], [341, 1164], [299, 1184], [199, 1125], [144, 1157], [56, 1168], [358, 1194]],
    [[615, 992], [748, 992], [737, 1098], [687, 1164], [582, 1106], [550, 1152], [459, 1164], [749, 1194]],
    [[1030, 983], [1149, 969], [1148, 1061], [1099, 1158], [995, 1088], [955, 1144], [866, 1167], [1121, 1194]],
]

let turtleAnchors = [[216, 395], [623, 396], [1027, 394], [209, 795], [612, 795], [1022, 795],
                     [212, 1172], [615, 1173], [1027, 1172]]
let turtleMarks = [
    [[164, 80], [302, 78], [270, 151], [242, 256], [164, 208], [140, 337], [82, 290], [290, 294]],
    [[566, 82], [714, 79], [670, 151], [640, 256], [565, 205], [552, 337], [487, 292], [696, 294]],
    [[976, 71], [1121, 65], [1085, 138], [1042, 248], [976, 198], [950, 336], [896, 284], [1104, 283]],
    [[172, 481], [315, 480], [281, 564], [229, 656], [161, 606], [134, 735], [74, 688], [271, 690]],
    [[599, 499], [744, 501], [711, 585], [642, 667], [560, 604], [530, 735], [476, 689], [669, 698]],
    [[1018, 523], [1177, 521], [1140, 611], [1044, 683], [968, 620], [933, 738], [880, 690], [1067, 705]],
    [[192, 1025], [334, 1021], [307, 1110], [259, 1140], [154, 1053], [133, 1140], [65, 1125], [314, 1154]],
    [[620, 989], [768, 984], [735, 1065], [671, 1111], [556, 1040], [538, 1140], [477, 1120], [705, 1151]],
    [[1021, 945], [1174, 946], [1141, 1021], [1063, 1085], [977, 1032], [939, 1140], [886, 1116], [1096, 1152]],
]

// Near eye, far eye, near forepaw and far forepaw on the 660px reference sheets.
let otterDetails = [
    [[136, 64], [170, 63], [126, 134], [167, 133]],
    [[345, 66], [382, 65], [336, 133], [378, 132]],
    [[565, 62], [599, 60], [555, 131], [594, 131]],
    [[141, 286], [174, 289], [119, 356], [160, 353]],
    [[365, 300], [398, 305], [316, 365], [360, 361]],
    [[591, 321], [622, 327], [534, 379], [567, 371]],
    [[159, 581], [194, 581], [149, 604], [184, 606]],
    [[369, 564], [405, 566], [348, 597], [386, 605]],
    [[581, 550], [618, 550], [546, 600], [582, 604]],
]
let foxDetails = [
    [[128, 77], [161, 74], [129, 156], [159, 155]],
    [[338, 80], [373, 75], [339, 157], [370, 155]],
    [[555, 75], [588, 70], [558, 155], [589, 155]],
    [[133, 301], [166, 293], [127, 378], [155, 377]],
    [[357, 316], [392, 311], [327, 382], [358, 379]],
    [[585, 335], [621, 333], [537, 385], [567, 385]],
    [[154, 608], [189, 606], [145, 629], [185, 629]],
    [[363, 572], [398, 568], [334, 627], [376, 626]],
    [[582, 558], [614, 551], [550, 627], [589, 627]],
]
let turtleDetails = [
    [[118, 70], [157, 66], [111, 154], [153, 154]],
    [[326, 72], [367, 66], [322, 154], [366, 153]],
    [[546, 64], [585, 58], [537, 150], [581, 149]],
    [[124, 286], [162, 284], [105, 364], [143, 365]],
    [[352, 297], [389, 294], [316, 367], [352, 367]],
    [[575, 310], [613, 307], [529, 370], [561, 369]],
    [[136, 577], [175, 571], [124, 606], [161, 606]],
    [[360, 553], [399, 547], [335, 606], [373, 606]],
    [[576, 529], [612, 522], [541, 606], [576, 606]],
]

func breath(_ pose: Pose, amount: Double, chest: Point, radius: Point) -> Pose {
    guard amount > 0 else { return pose }
    var frame = pose
    let left = max(0, Int(chest.x - radius.x))
    let right = min(width - 1, Int(chest.x + radius.x))
    let top = max(0, Int(chest.y - radius.y))
    let bottom = min(height - 1, Int(chest.y + radius.y))
    for y in top...bottom {
        for x in left...right {
            let u = (Double(x) - chest.x) / radius.x
            let v = (Double(y) - chest.y) / radius.y
            let feather = max(0, 1 - u * u - v * v)
            let lift = amount * feather * feather
            let i = y * stride + x * 4
            for k in 0..<4 {
                let value = sample(pose.pixels, Double(x), Double(y) + lift, k)
                frame.pixels[i + k] = UInt8(clamping: Int(value.rounded()))
            }
        }
    }
    return frame
}

func blink(_ upright: Pose, closed: Pose, eyes: [(Point, Point)]) -> Pose {
    var frame = upright
    for (openEye, closedEye) in eyes {
        let centerX = Int(openEye.x.rounded())
        let centerY = Int(openEye.y.rounded())
        for y in (centerY - 18)...(centerY + 18) {
            for x in (centerX - 22)...(centerX + 22) {
                let u = (Double(x) - openEye.x) / 22
                let v = (Double(y) - openEye.y) / 18
                let overlap = min(1, max(0, (1 - u * u - v * v) * 2.5))
                guard overlap > 0 else { continue }
                let pointX = Double(x) - openEye.x + closedEye.x
                let pointY = Double(y) - openEye.y + closedEye.y
                let i = y * stride + x * 4
                for k in 0..<4 {
                    let patch = sample(closed.pixels, pointX, pointY, k)
                    let value = Double(upright.pixels[i + k]) * (1 - overlap) + patch * overlap
                    frame.pixels[i + k] = UInt8(clamping: Int(value.rounded()))
                }
            }
        }
    }
    return frame
}

func importMotion(_ sheet: CGImage, species: String, anchors: [[Int]], landmarks: [[[Int]]],
                  scale: Double, details: [[[Int]]]) throws {
    let poses = anchors.indices.map { cell in
        let marks = landmarks[cell] + details[cell].map { $0.map { Int((Double($0) * 1.9).rounded()) } }
        return extract(sheet, cell: cell, anchor: anchors[cell], marks: marks, scale: scale)
    }
    let upright = poses[0]
    let eyeRange = landmarks[0].count..<(landmarks[0].count + 2)
    let closed = blink(upright, closed: poses[1],
                       eyes: Array(zip(upright.landmarks[eyeRange], poses[1].landmarks[eyeRange])))
    let idle = (0..<20).map { i in
        let inhale = pow(sin(.pi * Double(i) / 19), 2)
        return breath(i == 14 ? closed : upright, amount: 1.3 * inhale,
                      chest: upright.landmarks[3], radius: Point(x: 91, y: 79))
    }
    // Guide the head and shoulders with the reference poses, but render every
    // lean from the same drawing so the facial features and contours stay intact.
    let posture = sequence([(0, upright), (12, poses[3]), (27, poses[4]), (47, poses[5])],
                           count: 48, singleDrawing: upright)
    let rising = sequence([(0, poses[6]), (6, poses[7]), (12, poses[8]), (24, posture[47])],
                          count: 25, easeEndpoints: true)
    // Awake frames share the tracking artwork. Sleep can reverse from whichever
    // posture was on screen when the session stopped.
    let wake = rising + (25..<48).map { frame in
        let progress = Double(47 - frame) / 23
        return posture[Int((progress * 47).rounded())]
    }
    let resting = poses[6]
    let sleep = (0..<16).map { i -> Pose in
        let t = (1 - cos(.pi * Double(i) / 15)) / 2
        let back = resting.landmarks[4]
        return breath(resting, amount: 1.1 * t,
                      chest: Point(x: back.x - 50, y: min(back.y - 25, baseline - 75)),
                      radius: Point(x: 76, y: 66))
    }
    for (state, frames) in [("Idle", idle), ("Posture", posture), ("Sleep", sleep), ("Wake", wake)] {
        for (index, pose) in frames.enumerated() {
            try writeImage("\(species)Companion\(state)\(index)", pixels: pose.pixels,
                           width: width, height: height, catalog: "SpeciesSprites")
        }
    }
    print("\(species): 20 idle, 48 posture, 16 sleep, 48 wake frames")
}

let args = CommandLine.arguments
guard args.count == 4 else { fatalError("Pass the otter, fox and turtle sheets, in that order") }
try importMotion(readSheet(args[1]), species: "Otter", anchors: otterAnchors, landmarks: otterMarks,
                 scale: 1.03, details: otterDetails)
try importMotion(readSheet(args[2]), species: "Fox", anchors: foxAnchors, landmarks: foxMarks,
                 scale: 0.95, details: foxDetails)
try importMotion(readSheet(args[3]), species: "Turtle", anchors: turtleAnchors, landmarks: turtleMarks,
                 scale: 1.03, details: turtleDetails)
