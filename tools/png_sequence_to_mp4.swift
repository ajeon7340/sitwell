import AVFoundation
import CoreGraphics
import Foundation

let arguments = CommandLine.arguments
guard arguments.count >= 4,
      let fps = Int32(arguments[1]) else { fatalError("usage: encoder FPS output.mp4 frame.png...") }
let output = URL(fileURLWithPath: arguments[2])
let paths = Array(arguments.dropFirst(3))
let width = 1200, height = 720
try? FileManager.default.removeItem(at: output)
let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width, AVVideoHeightKey: height,
])
input.expectsMediaDataInRealTime = false
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
    sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                  kCVPixelBufferWidthKey as String: width,
                                  kCVPixelBufferHeightKey as String: height])
guard writer.canAdd(input) else { fatalError("cannot add writer input") }
writer.add(input)
guard writer.startWriting() else { fatalError("start failed: \(writer.error?.localizedDescription ?? "unknown")") }
writer.startSession(atSourceTime: .zero)
for (index, path) in paths.enumerated() {
    while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("image") }
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferCGImageCompatibilityKey as String: true,
                         kCVPixelBufferCGBitmapContextCompatibilityKey as String: true] as CFDictionary,
                        &buffer)
    guard let pixel = buffer else { fatalError("buffer") }
    CVPixelBufferLockBaseAddress(pixel, [])
    let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.setFillColor(CGColor(red: 23/255, green: 28/255, blue: 38/255, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    CVPixelBufferUnlockBaseAddress(pixel, [])
    guard adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(index), timescale: fps)) else {
        fatalError("append failed: \(writer.error?.localizedDescription ?? "unknown")")
    }
}
input.markAsFinished()
let semaphore = DispatchSemaphore(value: 0)
writer.finishWriting {
    print("writer status: \(writer.status.rawValue) \(writer.error?.localizedDescription ?? "OK")")
    semaphore.signal()
}
semaphore.wait()
exit(writer.status == .completed ? 0 : 1)
