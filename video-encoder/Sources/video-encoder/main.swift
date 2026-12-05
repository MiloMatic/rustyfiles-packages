// The "Video encoder" package's program: video-encoder encode <preset id> <file>…
// Makes a new file beside each video (the original is never changed), with AVFoundation, so
// the Mac's own hardware encoders do the work. Speaks rustyfiles' package protocol
// (marketplace/README.md): {"type":"progress"} and {"type":"created"} lines on stdout, the
// reason on stderr and a code other than 0 when something failed.
@preconcurrency import AVFoundation
import EncoderCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

func say(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

/// The file being written, removed if the run is stopped (rustyfiles' card ends it with SIGTERM).
nonisolated(unsafe) var writing: URL?

func handleStop() {
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    source.setEventHandler {
        if let w = writing { try? FileManager.default.removeItem(at: w); removeLeftovers(of: w) }
        exit(143)
    }
    source.resume()
    stopSource = source
}
nonisolated(unsafe) var stopSource: DispatchSourceSignal?

/// Progress over all the files: file `index` of `count` is `part` (0…1) done.
func progress(_ index: Int, _ count: Int, _ part: Double) {
    let done = Int((Double(index) + min(max(part, 0), 1)) * 1000)
    say(["type": "progress", "done": done, "total": count * 1000])
}

// MARK: video

func encodeVideo(_ input: URL, to output: URL, _ p: Preset, codec: Codec, report: @escaping (Double) -> Void) async throws {
    let asset = AVURLAsset(url: input, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    guard try await asset.load(.isReadable) else {
        throw Failure("macOS cannot read this video. MKV, WebM, AVI and some other kinds need another program.")
    }
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure("There is no picture in it.") }
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    let (natural, preferred, nominal, sourceRate, formats) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate, .formatDescriptions)
    let duration = try await asset.load(.duration)
    let timeRange = try await track.load(.timeRange)

    let upright = CGRect(origin: .zero, size: natural).applying(preferred).size
    let shown = CGSize(width: abs(upright.width), height: abs(upright.height))
    let render = renderSize(shown, p.frame)
    let fps = frameRate(source: Double(nominal), maxFPS: p.maxFPS)

    // the pictures, turned upright, scaled and cropped, at the new frame rate
    let composition = AVMutableVideoComposition()
    composition.renderSize = render
    composition.frameDuration = CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
    // HDR from a phone becomes the standard colours every platform shows the same way
    composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    layer.setTransform(placement(natural: natural, preferred: preferred, render: render, frame: p.frame), at: .zero)
    instruction.layerInstructions = [layer]
    composition.instructions = [instruction]

    let reader = try AVAssetReader(asset: asset)
    let videoOut = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
    ])
    videoOut.videoComposition = composition
    videoOut.alwaysCopiesSampleData = false
    reader.add(videoOut)
    var audioOut: AVAssetReaderAudioMixOutput?
    if !audioTracks.isEmpty {
        let a = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        a.alwaysCopiesSampleData = false
        reader.add(a)
        audioOut = a
    }

    let writer = try AVAssetWriter(outputURL: output, fileType: codec == .prores ? .mov : .mp4)
    // the index at the start, so a post starts playing before it is all loaded
    writer.shouldOptimizeForNetworkUse = true
    var video: [String: Any] = [
        AVVideoWidthKey: Int(render.width), AVVideoHeightKey: Int(render.height),
        AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
    ]
    switch codec {
    case .prores:
        video[AVVideoCodecKey] = AVVideoCodecType.proRes422
    case .h264, .hevc:
        video[AVVideoCodecKey] = codec == .h264 ? AVVideoCodecType.h264 : AVVideoCodecType.hevc
        video[AVVideoCompressionPropertiesKey] = [
            AVVideoAverageBitRateKey: videoBitRate(p, render: render, fps: fps, source: shown, sourceRate: Double(sourceRate)),
            AVVideoProfileLevelKey: codec == .h264 ? AVVideoProfileLevelH264HighAutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel as String,
            // a key frame every 2 seconds, as the platforms ask
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
            AVVideoExpectedSourceFrameRateKey: fps,
            AVVideoAllowFrameReorderingKey: true,
        ] as [String: Any]
    }
    let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: video)
    videoIn.expectsMediaDataInRealTime = false
    writer.add(videoIn)
    var audioIn: AVAssetWriterInput?
    if audioOut != nil {
        let settings: [String: Any] = codec == .prores
            ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
               AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
            : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: p.audioBitRate]
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        a.expectsMediaDataInRealTime = false
        writer.add(a)
        audioIn = a
    }

    guard reader.startReading() else { throw readFailure(reader.error, format: formats.first) }
    guard writer.startWriting() else { throw Failure(writer.error?.localizedDescription ?? "The new file could not be written.") }
    writer.startSession(atSourceTime: timeRange.start)

    let total = max(duration.seconds, 0.001)
    // the picture and the sound each fed on a queue of its own, as the writer asks for them
    let group = DispatchGroup()
    func pump(_ input: AVAssetWriterInput, _ output: AVAssetReaderOutput, isVideo: Bool) {
        group.enter()
        // each is used only on its own queue, one at a time
        nonisolated(unsafe) let input = input, output = output
        var last = Date.distantPast
        input.requestMediaDataWhenReady(on: DispatchQueue(label: isVideo ? "video" : "audio")) {
            while input.isReadyForMoreMediaData {
                guard let sample = output.copyNextSampleBuffer() else {
                    input.markAsFinished()
                    group.leave()
                    return
                }
                if isVideo, Date().timeIntervalSince(last) > 0.25 {
                    last = Date()
                    report(CMSampleBufferGetPresentationTimeStamp(sample).seconds / total)
                }
                if !input.append(sample) {
                    input.markAsFinished()
                    group.leave()
                    return
                }
            }
        }
    }
    pump(videoIn, videoOut, isVideo: true)
    if let audioIn, let audioOut { pump(audioIn, audioOut, isVideo: false) }
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in group.notify(queue: .global()) { done.resume() } }
    if reader.status == .failed {
        writer.cancelWriting()
        throw readFailure(reader.error, format: formats.first)
    }
    await writer.finishWriting()
    if writer.status != .completed {
        throw Failure(writer.error?.localizedDescription ?? "The new file could not be written.")
    }
}

/// Why the pictures could not be read, naming the kind of video when macOS has no decoder for
/// it (VP9 and AV1 from the web, for instance), since "Cannot Decode" alone says nothing.
func readFailure(_ error: Error?, format: CMFormatDescription?) -> Failure {
    let code = (error as? AVError)?.code
    if code == .decoderNotFound || code == .decodeFailed || code == .fileFormatNotRecognized, let format {
        let fourCC = CMFormatDescriptionGetMediaSubType(format)
        let name = [kCMVideoCodecType_VP9: "VP9", kCMVideoCodecType_AV1: "AV1"][fourCC]
            ?? String(bytes: withUnsafeBytes(of: fourCC.bigEndian) { Array($0) }, encoding: .ascii)?.trimmingCharacters(in: .whitespaces)
            ?? "this kind"
        return Failure("macOS cannot decode \(name) video, so it needs another program.")
    }
    return Failure(error?.localizedDescription ?? "The video could not be read.")
}

// MARK: sound only

func encodeAudio(_ input: URL, to output: URL, report: @escaping (Double) -> Void) async throws {
    let asset = AVURLAsset(url: input)
    guard try await asset.load(.isReadable) else { throw Failure("macOS cannot read this file.") }
    guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw Failure("There is no sound in it.") }
    guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
        throw Failure("The sound cannot be saved as M4A.")
    }
    let ticker = Task {
        while !Task.isCancelled {
            report(Double(session.progress))
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
    defer { ticker.cancel() }
    try await session.export(to: output, as: .m4a)
}

// MARK: GIF

func encodeGIF(_ input: URL, to output: URL, width: Int, fps: Int, maxSeconds: Double, report: @escaping (Double) -> Void) async throws {
    let asset = AVURLAsset(url: input)
    guard try await asset.load(.isReadable) else { throw Failure("macOS cannot read this video.") }
    let length = min(try await asset.load(.duration).seconds, maxSeconds)
    guard length > 0 else { throw Failure("The video is empty.") }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: width, height: width * 4)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
    let count = max(1, Int(length * Double(fps)))
    guard let dest = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, count, nil) else {
        throw Failure("The GIF could not be written.")
    }
    CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 1.0 / Double(fps)]] as CFDictionary
    for i in 0..<count {
        let t = CMTime(seconds: Double(i) / Double(fps), preferredTimescale: 600)
        let image = try await generator.image(at: t).image
        CGImageDestinationAddImage(dest, image, frameProps)
        if i % 6 == 0 { report(Double(i) / Double(count)) }
    }
    guard CGImageDestinationFinalize(dest) else { throw Failure("The GIF could not be written.") }
}

// MARK: main

/// AVAssetWriter, putting the index at the start (shouldOptimizeForNetworkUse), writes a
/// "<name>.sb-…" copy beside the file and removes it a moment after finishWriting returns;
/// when the program ends first (after the last file), it is left in the user's folder.
func removeLeftovers(of part: URL) {
    let dir = part.deletingLastPathComponent()
    let prefix = part.lastPathComponent + ".sb-"
    for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasPrefix(prefix) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 3, args[0] == "encode", let p = preset(args[1]) else {
    FileHandle.standardError.write(Data("usage: video-encoder encode <\(presets.map(\.id).joined(separator: "|"))> <file>…\n".utf8))
    exit(2)
}
handleStop()
let files = args.dropFirst(2).map { URL(fileURLWithPath: $0) }
var failed: [String] = []
let fm = FileManager.default

for (i, input) in files.enumerated() {
    let dir = input.deletingLastPathComponent()
    let target = freeName(for: input, suffix: p.suffix, ext: p.fileExtension, in: dir) { fm.fileExists(atPath: $0.path) }
    // written under a hidden name and renamed once complete, so the folder never shows half a file
    let part = dir.appendingPathComponent(".\(target.lastPathComponent).encoding")
    try? fm.removeItem(at: part)
    writing = part
    progress(i, files.count, 0)
    let report: (Double) -> Void = { progress(i, files.count, $0) }
    do {
        switch p.output {
        case .video(let codec): try await encodeVideo(input, to: part, p, codec: codec, report: report)
        case .audio: try await encodeAudio(input, to: part, report: report)
        case let .gif(width, fps, maxSeconds): try await encodeGIF(input, to: part, width: width, fps: fps, maxSeconds: maxSeconds, report: report)
        }
        try fm.moveItem(at: part, to: target)
        say(["type": "created", "path": target.path])
        removeLeftovers(of: part)
    } catch {
        try? fm.removeItem(at: part)
        removeLeftovers(of: part)
        failed.append("\(input.lastPathComponent): \(error)")
    }
    writing = nil
    progress(i + 1, files.count, 0)
}

if !failed.isEmpty {
    FileHandle.standardError.write(Data((failed.joined(separator: "\n") + "\n").utf8))
    exit(1)
}
