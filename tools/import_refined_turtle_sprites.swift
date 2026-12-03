import AppKit
import CoreGraphics
import Foundation

/// Imports the hand-authored 3×2 turtle motion sheets into a production asset catalog.
///
/// The image generator is deliberately asked for a cream backing rather than a transparent
/// canvas, because it yields cleaner painted edges. This importer removes only the
/// edge-connected cream field, retains the painted turtle, and pins every drawing's feet to
/// the same baseline so it can be swapped at 60 Hz without visual hopping.

struct Sheet {
    let image: CGImage
    let width: Int
    let height: Int
    let pixels: [UInt8]
}

struct FrameRef {
    let sheet: Int
    let cell: Int
}

let args = CommandLine.arguments
guard args.count == 6 else {
    fputs("Usage: import_refined_turtle_sprites idle.png postureStart.png postureDeep.png tuck.png sleep.png\n", stderr)
    exit(2)
}

let inputURLs = args.dropFirst().map(URL.init(fileURLWithPath:))
let assetsURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Resources/SpeciesSprites.xcassets", isDirectory: true)

func rgbaPixels(from image: CGImage) -> [UInt8] {
    let width = image.width
    let height = image.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ) else {
        fatalError("Could not create bitmap context")
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return pixels
}

func loadSheet(_ url: URL) -> Sheet {
    guard let image = NSImage(contentsOf: url),
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        fatalError("Could not load \(url.path)")
    }
    guard cgImage.width % 3 == 0, cgImage.height % 2 == 0 else {
        fatalError("Expected a 3×2 sheet: \(url.lastPathComponent)")
    }
    return Sheet(image: cgImage, width: cgImage.width, height: cgImage.height, pixels: rgbaPixels(from: cgImage))
}

let sheets = inputURLs.map(loadSheet)

func normalizedCell(from sheet: Sheet, cell: Int) -> (image: CGImage, maxY: Int) {
    let cellWidth = sheet.width / 3
    let cellHeight = sheet.height / 2
    let column = cell % 3
    let row = cell / 3
    var pixels = [UInt8](repeating: 0, count: cellWidth * cellHeight * 4)

    for y in 0..<cellHeight {
        for x in 0..<cellWidth {
            let source = ((row * cellHeight + y) * sheet.width + column * cellWidth + x) * 4
            let destination = (y * cellWidth + x) * 4
            pixels[destination] = sheet.pixels[source]
            pixels[destination + 1] = sheet.pixels[source + 1]
            pixels[destination + 2] = sheet.pixels[source + 2]
            pixels[destination + 3] = sheet.pixels[source + 3]
        }
    }

    // Flood only the field connected to a cell edge. The dark painted outline is a natural
    // barrier, which leaves the cream belly untouched even though it resembles the backdrop.
    var visited = [Bool](repeating: false, count: cellWidth * cellHeight)
    var queue = [(Int, Int)]()
    func isBackdrop(_ pixelIndex: Int) -> Bool {
        let red = Int(pixels[pixelIndex])
        let green = Int(pixels[pixelIndex + 1])
        let blue = Int(pixels[pixelIndex + 2])
        // The generated backing is a pale, low-saturation cream. Checking this explicitly
        // prevents the edge flood from travelling through the similarly light cream belly.
        return red > 228 && green > 212 && blue > 198 && red - blue < 42
    }
    func enqueue(_ x: Int, _ y: Int) {
        let index = y * cellWidth + x
        guard !visited[index], isBackdrop(index * 4) else { return }
        visited[index] = true
        queue.append((x, y))
    }
    for x in 0..<cellWidth { enqueue(x, 0); enqueue(x, cellHeight - 1) }
    for y in 1..<(cellHeight - 1) { enqueue(0, y); enqueue(cellWidth - 1, y) }

    var head = 0
    let neighborDistance = 48
    while head < queue.count {
        let (x, y) = queue[head]
        head += 1
        let pixelIndex = (y * cellWidth + x) * 4
        pixels[pixelIndex + 3] = 0
        for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
            guard nx >= 0, nx < cellWidth, ny >= 0, ny < cellHeight else { continue }
            let position = ny * cellWidth + nx
            guard !visited[position] else { continue }
            let neighborIndex = position * 4
            let delta = max(
                abs(Int(pixels[pixelIndex]) - Int(pixels[neighborIndex])),
                abs(Int(pixels[pixelIndex + 1]) - Int(pixels[neighborIndex + 1])),
                abs(Int(pixels[pixelIndex + 2]) - Int(pixels[neighborIndex + 2]))
            )
            if isBackdrop(neighborIndex), delta <= neighborDistance {
                visited[position] = true
                queue.append((nx, ny))
            }
        }
    }

    var maxY = 0
    for y in 0..<cellHeight {
        for x in 0..<cellWidth where pixels[(y * cellWidth + x) * 4 + 3] > 0 {
            maxY = max(maxY, y)
        }
    }

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: &pixels,
        width: cellWidth,
        height: cellHeight,
        bitsPerComponent: 8,
        bytesPerRow: cellWidth * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ), let image = context.makeImage() else {
        fatalError("Could not create cell image")
    }
    return (image, maxY)
}

var cellCache = [String: (image: CGImage, maxY: Int)]()
func processedCell(_ reference: FrameRef) -> (image: CGImage, maxY: Int) {
    let key = "\(reference.sheet)-\(reference.cell)"
    if let cached = cellCache[key] { return cached }
    let processed = normalizedCell(from: sheets[reference.sheet], cell: reference.cell)
    cellCache[key] = processed
    return processed
}

func writeAsset(named name: String, reference: FrameRef) throws {
    let source = processedCell(reference)
    let targetSize = CGSize(width: 800, height: 720)
    let scale: CGFloat = 1.40
    let baseline: CGFloat = 704
    let destination = CGRect(
        x: (targetSize.width - 512 * scale) / 2,
        y: baseline - CGFloat(source.maxY + 1) * scale,
        width: 512 * scale,
        height: 512 * scale
    )
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: Int(targetSize.width),
        height: Int(targetSize.height),
        bitsPerComponent: 8,
        bytesPerRow: Int(targetSize.width) * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ) else { fatalError("Could not create output context") }
    context.clear(CGRect(origin: .zero, size: targetSize))
    context.interpolationQuality = .high
    context.draw(source.image, in: destination)
    guard let output = context.makeImage(),
          let data = NSBitmapImageRep(cgImage: output).representation(using: .png, properties: [:]) else {
        fatalError("Could not encode \(name)")
    }

    let setURL = assetsURL.appendingPathComponent("\(name).imageset", isDirectory: true)
    try FileManager.default.createDirectory(at: setURL, withIntermediateDirectories: true)
    let fileName = "\(name).png"
    try data.write(to: setURL.appendingPathComponent(fileName), options: .atomic)
    let contents = """
    {
      "images" : [
        {
          "filename" : "\(fileName)",
          "idiom" : "universal",
          "scale" : "1x"
        },
        {
          "idiom" : "universal",
          "scale" : "2x"
        },
        {
          "idiom" : "universal",
          "scale" : "3x"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }
    """
    try contents.data(using: .utf8)!.write(to: setURL.appendingPathComponent("Contents.json"), options: .atomic)
}

let idleCycle = [0, 1, 2, 3, 4, 5, 4, 3, 2, 1, 0, 1, 2, 3, 4, 5, 4, 3, 2, 1]
for (index, cell) in idleCycle.enumerated() {
    try writeAsset(named: "TurtleRefinedIdle\(index)", reference: FrameRef(sheet: 0, cell: cell))
}

let postureSources = (0..<6).map { FrameRef(sheet: 1, cell: $0) } + (0..<6).map { FrameRef(sheet: 2, cell: $0) }
for index in 0..<48 {
    let sourceIndex = Int((Double(index) * Double(postureSources.count - 1) / 47).rounded())
    try writeAsset(named: "TurtleRefinedPosture\(index)", reference: postureSources[sourceIndex])
}

let sleepCycle = [0, 1, 2, 3, 4, 5, 4, 3, 2, 1, 0, 1, 2, 3, 4, 3]
for (index, cell) in sleepCycle.enumerated() {
    try writeAsset(named: "TurtleRefinedSleep\(index)", reference: FrameRef(sheet: 4, cell: cell))
}

let wakeSources =
    [5, 4, 3, 2, 1, 0].map { FrameRef(sheet: 3, cell: $0) } +
    [4, 3, 2, 1, 0].map { FrameRef(sheet: 2, cell: $0) } +
    [4, 3, 2, 1, 0].map { FrameRef(sheet: 1, cell: $0) }
for (index, source) in wakeSources.enumerated() {
    try writeAsset(named: "TurtleRefinedWake\(index)", reference: source)
}

print("Imported 100 refined turtle sprite assets into \(assetsURL.path)")
