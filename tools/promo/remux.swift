import Foundation
import AVFoundation

// usage: remux <video> <audio> <out.mp4>
let args = CommandLine.arguments
guard args.count >= 4 else { fputs("usage: remux <video> <audio> <out>\n", stderr); exit(2) }
let video = AVURLAsset(url: URL(fileURLWithPath: args[1]))
let audio = AVURLAsset(url: URL(fileURLWithPath: args[2]))
let outURL = URL(fileURLWithPath: args[3])
let composition = AVMutableComposition()
guard let videoTrack = video.tracks(withMediaType: .video).first,
      let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
    fputs("no video track\n", stderr); exit(3)
}
try compVideo.insertTimeRange(CMTimeRange(start: .zero, duration: video.duration), of: videoTrack, at: .zero)
if let audioTrack = audio.tracks(withMediaType: .audio).first,
   let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
    try compAudio.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(video.duration, audio.duration)), of: audioTrack, at: .zero)
}
try? FileManager.default.removeItem(at: outURL)
guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
    fputs("exporter failed\n", stderr); exit(4)
}
exporter.outputURL = outURL
exporter.outputFileType = .mp4
exporter.shouldOptimizeForNetworkUse = true
let sem = DispatchSemaphore(value: 0)
exporter.exportAsynchronously { sem.signal() }
sem.wait()
guard exporter.status == .completed else {
    fputs("export failed: \(String(describing: exporter.error))\n", stderr); exit(5)
}
let result = AVURLAsset(url: outURL)
print("wrote", outURL.path, "duration", CMTimeGetSeconds(result.duration), "tracks", result.tracks.map { $0.mediaType.rawValue })
