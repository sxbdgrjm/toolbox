import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
import CoreVideo

// usage: encode <framesDir> <out.mp4> [audio.wav]
let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("usage: encode <framesDir> <out.mp4> [audio.wav]\n", stderr)
    exit(2)
}
let framesDir = URL(fileURLWithPath: args[1])
let outputURL = URL(fileURLWithPath: args[2])
let audioURL: URL? = args.count > 3 ? URL(fileURLWithPath: args[3]) : nil

let width = 1920
let height = 1080
let fps: Int32 = 30

let files = try FileManager.default.contentsOfDirectory(at: framesDir, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension.lowercased() == "png" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
guard !files.isEmpty else { fputs("no frames\n", stderr); exit(3) }

let tempVideo = FileManager.default.temporaryDirectory.appendingPathComponent("toolbox-promo-video-\(UUID().uuidString).mp4")
try? FileManager.default.removeItem(at: tempVideo)
try? FileManager.default.removeItem(at: outputURL)

let writer = try AVAssetWriter(outputURL: tempVideo, fileType: .mp4)
let settings: [String: Any] = [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width,
    AVVideoHeightKey: height,
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 15_000_000,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        AVVideoMaxKeyFrameIntervalKey: 60,
        AVVideoAllowFrameReorderingKey: true,
    ],
]
let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
input.expectsMediaDataInRealTime = false
let attributes: [String: Any] = [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: width,
    kCVPixelBufferHeightKey as String: height,
    kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
]
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
guard writer.canAdd(input) else { fputs("cannot add video input\n", stderr); exit(4) }
writer.add(input)
guard writer.startWriting() else { fputs("startWriting failed: \(String(describing: writer.error))\n", stderr); exit(5) }
writer.startSession(atSourceTime: .zero)

let colorSpace = CGColorSpaceCreateDeviceRGB()
let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

for (i, file) in files.enumerated() {
    while !input.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.003)
    }
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fputs("cannot read \(file.path)\n", stderr); exit(6)
    }
    guard let pool = adaptor.pixelBufferPool else { fputs("no pixel buffer pool\n", stderr); exit(7) }
    var pixelBuffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
    guard let buffer = pixelBuffer else { fputs("no pixel buffer\n", stderr); exit(8) }

    CVPixelBufferLockBaseAddress(buffer, [])
    if let base = CVPixelBufferGetBaseAddress(buffer) {
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        if let ctx = CGContext(data: base, width: width, height: height,
                               bitsPerComponent: 8, bytesPerRow: rowBytes,
                               space: colorSpace, bitmapInfo: bitmapInfo) {
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])

    let time = CMTime(value: Int64(i), timescale: fps)
    if !adaptor.append(buffer, withPresentationTime: time) {
        fputs("append failed at \(i): \(String(describing: writer.error))\n", stderr); exit(9)
    }
    if i % 60 == 0 { print("encoded frame \(i)/\(files.count)") }
}

input.markAsFinished()
let sem = DispatchSemaphore(value: 0)
writer.finishWriting { sem.signal() }
sem.wait()

guard writer.status == .completed else {
    fputs("writer failed: \(String(describing: writer.error))\n", stderr)
    exit(10)
}
print("video written \(tempVideo.path)")

if let audioURL {
    let composition = AVMutableComposition()
    let videoAsset = AVURLAsset(url: tempVideo)
    let audioAsset = AVURLAsset(url: audioURL)
    let duration = videoAsset.duration

    guard let videoTrack = videoAsset.tracks(withMediaType: .video).first,
          let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
        fputs("cannot compose video\n", stderr); exit(11)
    }
    try compVideo.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: videoTrack, at: .zero)

    if let audioTrack = audioAsset.tracks(withMediaType: .audio).first,
       let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
        let audioDuration = CMTimeMinimum(duration, audioAsset.duration)
        try compAudio.insertTimeRange(CMTimeRange(start: .zero, duration: audioDuration), of: audioTrack, at: .zero)
    }

    guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
        fputs("cannot create exporter\n", stderr); exit(12)
    }
    exporter.outputURL = outputURL
    exporter.outputFileType = .mp4
    exporter.shouldOptimizeForNetworkUse = true

    let exportSem = DispatchSemaphore(value: 0)
    exporter.exportAsynchronously { exportSem.signal() }
    exportSem.wait()
    guard exporter.status == .completed else {
        fputs("export failed: \(String(describing: exporter.error))\n", stderr); exit(13)
    }
    try? FileManager.default.removeItem(at: tempVideo)
    print("muxed -> \(outputURL.path)")
} else {
    try? FileManager.default.removeItem(at: outputURL)
    try FileManager.default.moveItem(at: tempVideo, to: outputURL)
    print("video -> \(outputURL.path)")
}

// verify
let finalAsset = AVURLAsset(url: outputURL)
print("duration:", CMTimeGetSeconds(finalAsset.duration))
print("tracks:", finalAsset.tracks.map { $0.mediaType.rawValue })
