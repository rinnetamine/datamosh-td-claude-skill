// mosh.swift: real H.264 bitstream datamosh on macOS (AVFoundation + VideoToolbox, nothing to install).
//
// Technique credit: Supermosh by Nino Filiu (@ninofiliu), https://supermosh.github.io
// (source: https://github.com/supermosh/supermosh.github.io). This file is an independent reimplementation.
//
// How it works (same idea as Supermosh / Avidemux moshing):
//   1. Encode clip A and clip B SEPARATELY with H.264, no B-frames, one keyframe each.
//   2. Join A's packets with B's packets but DROP B's keyframe (I-frame removal).
//      Optionally repeat one of B's P-frames N times (P-frame duplication = "bloom").
//   3. Decode the joined stream. B's motion vectors and residuals land on A's picture -> datamosh.
//   4. Write PNG frames and/or a clean, shareable H.264 .mp4 of the decoded result.
//
// Build:  swiftc -O mosh.swift -o mosh
// Usage:  mosh --a A.mov --b B.mov [options]
//   --a PATH          clip whose last picture gets moshed (the "old" image)
//   --a-time SEC      take A as a single still frame at this time (default: use A from --a-start for --a-frames)
//   --a-start SEC     start of A (default 0)
//   --a-frames N      frames of A to play before the mosh (default 1)
//   --b PATH          clip that supplies the motion (the "new" video)
//   --b-start SEC     start of B (default 0)
//   --frames N        frames of B to use, keyframe excluded (default 180)
//   --fps N           output frame rate (default 30); clips are resampled to it
//   --size WxH        output size, stretched (default 1280x720)
//   --bitrate BPS     encoder bitrate (default 12000000)
//   --bloom F:N       repeat B's P-frame number F (1-based, after the dropped keyframe) N extra times
//   --png DIR         write decoded frames as DIR/f0000.png ...
//   --mp4 FILE        write the decoded result as a normal H.264 .mp4 (plays everywhere)
//   --raw FILE        also keep the joined, still-broken .mov (decoders will mosh it on playback)

import Foundation
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// ---------- args ----------
var opts: [String: String] = [:]
var i = 1
let argv = CommandLine.arguments
while i < argv.count {
    let k = argv[i]
    if k.hasPrefix("--"), i + 1 < argv.count { opts[String(k.dropFirst(2))] = argv[i + 1]; i += 2 } else { i += 1 }
}
func die(_ m: String) -> Never { FileHandle.standardError.write((m + "\n").data(using: .utf8)!); exit(1) }
guard let aPath = opts["a"], let bPath = opts["b"] else { die("need --a and --b (see header for usage)") }
let fps = Int32(opts["fps"] ?? "30")!
let size = (opts["size"] ?? "1280x720").split(separator: "x").map { Int($0)! }
let W = size[0], H = size[1]
let bitrate = Int(opts["bitrate"] ?? "12000000")!
let nB = Int(opts["frames"] ?? "180")!
let aFrames = Int(opts["a-frames"] ?? "1")!
let ci = CIContext()
let tmp = URL(fileURLWithPath: NSTemporaryDirectory())

// ---------- frames ----------
func pixelBuffer(_ img: CIImage) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    let e = img.extent
    ci.render(img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
        .concatenating(CGAffineTransform(scaleX: CGFloat(W) / e.width, y: CGFloat(H) / e.height))), to: pb!)
    return pb!
}

/// Frames of a clip resampled to `fps`, starting at `start`.
func readFrames(_ path: String, _ start: Double, _ count: Int) -> [CVPixelBuffer] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = asset.tracks(withMediaType: .video).first else { die("no video track in \(path)") }
    let r = try! AVAssetReader(asset: asset)
    r.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                              duration: CMTime(seconds: Double(count) / Double(fps) + 0.5, preferredTimescale: 600))
    let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    r.add(o); r.startReading()
    var src: [(Double, CIImage)] = []
    while let sb = o.copyNextSampleBuffer() {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
        // render to our size right away so we don't hold full-size frames
        src.append((CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb)), CIImage(cvPixelBuffer: pixelBuffer(CIImage(cvPixelBuffer: pb)))))
    }
    if src.isEmpty { die("could not decode frames from \(path)") }
    var out: [CVPixelBuffer] = []
    var j = 0
    for k in 0..<count {
        let t = start + Double(k) / Double(fps)
        while j + 1 < src.count && src[j + 1].0 <= t + 1e-4 { j += 1 }
        out.append(pixelBuffer(src[j].1))
    }
    return out
}

func still(_ path: String, _ t: Double) -> CVPixelBuffer {
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    guard let cg = try? g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) else { die("could not read frame at \(t)s from \(path)") }
    return pixelBuffer(CIImage(cgImage: cg))
}

// ---------- encode / packets ----------
func encode(_ frames: [CVPixelBuffer], _ url: URL, mosh: Bool) {
    try? FileManager.default.removeItem(at: url)
    let w = try! AVAssetWriter(outputURL: url, fileType: url.pathExtension == "mp4" ? .mp4 : .mov)
    var comp: [String: Any] = [AVVideoAverageBitRateKey: bitrate, AVVideoAllowFrameReorderingKey: false,
                               AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
    if mosh { comp[AVVideoMaxKeyFrameIntervalKey] = 1_000_000; comp[AVVideoMaxKeyFrameIntervalDurationKey] = 100_000 }
    let inp = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W,
                                                                    AVVideoHeightKey: H, AVVideoCompressionPropertiesKey: comp])
    inp.expectsMediaDataInRealTime = false
    let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: inp, sourcePixelBufferAttributes: nil)
    w.add(inp); w.startWriting(); w.startSession(atSourceTime: .zero)
    for (n, f) in frames.enumerated() {
        while !inp.isReadyForMoreMediaData { usleep(500) }
        ad.append(f, withPresentationTime: CMTime(value: Int64(n), timescale: fps))
    }
    inp.markAsFinished()
    let s = DispatchSemaphore(value: 0); w.finishWriting { s.signal() }; s.wait()
    if w.status != .completed { die("encode failed: \(w.error?.localizedDescription ?? "?")") }
}

func packets(_ url: URL) -> [CMSampleBuffer] {
    let asset = AVURLAsset(url: url)
    let r = try! AVAssetReader(asset: asset)
    let o = AVAssetReaderTrackOutput(track: asset.tracks(withMediaType: .video)[0], outputSettings: nil)   // compressed packets
    r.add(o); r.startReading()
    var p: [CMSampleBuffer] = []
    while let sb = o.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(sb) > 0 { p.append(sb) } }
    return p
}
func isKey(_ sb: CMSampleBuffer) -> Bool {
    guard let at = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[CFString: Any]], let d = at.first else { return true }
    return !((d[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
}

// ---------- build A and B ----------
let aClip: [CVPixelBuffer]
if let at = opts["a-time"] {
    let s = still(aPath, Double(at)!)
    aClip = Array(repeating: s, count: max(1, aFrames))
} else {
    aClip = readFrames(aPath, Double(opts["a-start"] ?? "0")!, max(1, aFrames))
}
let bClip = readFrames(bPath, Double(opts["b-start"] ?? "0")!, nB + 1)
let aMov = tmp.appendingPathComponent("mosh_a.mov"), bMov = tmp.appendingPathComponent("mosh_b.mov")
encode(aClip, aMov, mosh: true)
encode(bClip, bMov, mosh: true)
let pa = packets(aMov), pb = packets(bMov)
let bKeys = pb.indices.filter { isKey(pb[$0]) }
if bKeys != [0] { FileHandle.standardError.write("warning: B has keyframes at \(bKeys); only the first is dropped\n".data(using: .utf8)!) }

// I-frame removal: A, then B without its keyframe. Optional bloom: repeat one P-frame.
var bP = Array(pb.dropFirst())
if let bl = opts["bloom"] {
    let parts = bl.split(separator: ":").map { Int($0)! }
    let f = min(max(parts[0], 1), bP.count) - 1
    bP.insert(contentsOf: Array(repeating: bP[f], count: parts[1]), at: f + 1)
}
let seq = pa + bP

// ---------- join ----------
let joined = opts["raw"].map { URL(fileURLWithPath: $0) } ?? tmp.appendingPathComponent("mosh_joined.mov")
try? FileManager.default.removeItem(at: joined)
let mw = try! AVAssetWriter(outputURL: joined, fileType: .mov)
let mi = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: CMSampleBufferGetFormatDescription(pa[0])!)
mw.add(mi); mw.startWriting(); mw.startSession(atSourceTime: .zero)
for (n, sb) in seq.enumerated() {
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: fps), presentationTimeStamp: CMTime(value: Int64(n), timescale: fps),
                                    decodeTimeStamp: CMTime(value: Int64(n), timescale: fps))
    var out: CMSampleBuffer?
    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sb, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &out)
    while !mi.isReadyForMoreMediaData { usleep(500) }
    mi.append(out!)
}
mi.markAsFinished()
let js = DispatchSemaphore(value: 0); mw.finishWriting { js.signal() }; js.wait()

// ---------- decode -> PNG / clean mp4 ----------
let ja = AVURLAsset(url: joined)
let dr = try! AVAssetReader(asset: ja)
let dout = AVAssetReaderTrackOutput(track: ja.tracks(withMediaType: .video)[0], outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
dr.add(dout); dr.startReading()
var decoded: [CVPixelBuffer] = []
var k = 0
if let dir = opts["png"] { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
while let sb = dout.copyNextSampleBuffer() {
    guard let px = CMSampleBufferGetImageBuffer(sb) else { continue }
    if let dir = opts["png"] {
        let cg = ci.createCGImage(CIImage(cvPixelBuffer: px), from: CGRect(x: 0, y: 0, width: W, height: H))!
        let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: String(format: "%@/f%04d.png", dir, k)) as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, cg, nil); CGImageDestinationFinalize(d)
    }
    if opts["mp4"] != nil { decoded.append(pixelBuffer(CIImage(cvPixelBuffer: px))) }
    k += 1
}
if let mp4 = opts["mp4"] { encode(decoded, URL(fileURLWithPath: mp4), mosh: false) }
print("frames: \(k)  (A: \(pa.count), B P-frames: \(bP.count))\(opts["png"].map { "  png: \($0)" } ?? "")\(opts["mp4"].map { "  mp4: \($0)" } ?? "")")
