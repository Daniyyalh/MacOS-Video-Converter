import Foundation
import AVFoundation
import CoreVideo

@main
struct SmokeTests {
    @MainActor
    static func main() async throws {
        let exact = try makeChunks(duration: 2400, seconds: 1200)
        precondition(exact.count == 2 && exact[1].duration == 1200)
        let remainder = try makeChunks(duration: 2701, seconds: 1200)
        precondition(remainder.count == 3 && remainder[2].duration == 301)
        let short = try makeChunks(duration: 4, seconds: 1200)
        precondition(short.count == 1 && short[0].duration == 4)
        for invalid in [0.0, -1.0, Double.nan, Double.infinity] {
            do { _ = try makeChunks(duration: 10, seconds: invalid); fatalError("Accepted invalid length") }
            catch is SplitError {} 
        }
        do { _ = try makeChunks(duration: 10001, seconds: 1); fatalError("Too many clips accepted") }
        catch is SplitError {}
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VideoSplitterTest-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("test.mp4")
        try await createVideo(source)
        if CommandLine.arguments.contains("--keep-sample") {
            let sample = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/Sample.mp4")
            try? FileManager.default.removeItem(at: sample)
            try FileManager.default.copyItem(at: source, to: sample)
        }
        let info = try await SplitEngine.inspect(source)
        precondition(abs(info.duration - 5) < 0.05)
        let engine = SplitEngine()
        try await engine.split(video: info, seconds: 2, destination: root)
        precondition(engine.outputFiles.count == 3)
        for (index, url) in engine.outputFiles.enumerated() {
            let output = try await SplitEngine.inspect(url)
            let expected = index == 2 ? 1.0 : 2.0
            precondition(abs(output.duration - expected) < 0.1, "Wrong duration: \(output.duration)")
            let asset = AVURLAsset(url: url)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            precondition(audio.count == 1, "Audio track lost")
            let frame = try await AVAssetImageGenerator(asset: asset).image(at: .zero)
            precondition(frame.image.width == 320 && frame.image.height == 180)
            print("PASS: \(url.lastPathComponent) — \(output.duration)s, audio + decodable video")
        }
        let firstFolder = engine.outputFolder
        let second = SplitEngine()
        try await second.split(video: info, seconds: 20, destination: root)
        precondition(second.outputFolder != firstFolder)
        precondition(FileManager.default.fileExists(atPath: engine.outputFiles[0].path))
        // Exercise cancellation through the same Task path as the app.
        let cancelled = SplitEngine()
        cancelled.start(video: info, minutes: 0.001, destination: root)
        cancelled.cancel()
        while cancelled.isRunning { try await Task.sleep(for: .milliseconds(25)) }
        precondition(cancelled.outputFiles.isEmpty && cancelled.status == "Cancelled")
        let interrupted = SplitEngine()
        interrupted.start(video: info, minutes: 0.01, destination: root)
        while interrupted.isRunning && interrupted.outputFolder == nil { try await Task.sleep(for: .milliseconds(1)) }
        interrupted.cancel()
        while interrupted.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        precondition(interrupted.status.hasPrefix("Cancelled"))
        if let folder = interrupted.outputFolder {
            let contents = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            precondition(contents.count == interrupted.outputFiles.count, "Partial output left after cancellation")
        }
        let invalidFile = root.appendingPathComponent("invalid.mp4")
        try Data("not a video".utf8).write(to: invalidFile)
        do { _ = try await SplitEngine.inspect(invalidFile); fatalError("Invalid source accepted") }
        catch {}
        print("PASS: boundaries, invalid inputs, remainder, short source, unique folders, cancellation, invalid video")
        try await testFLV(source: source, root: root)
        print("All smoke tests passed.")
    }

    @MainActor
    static func testFLV(source: URL, root: URL) async throws {
        let tempRoot = FileManager.default.temporaryDirectory
        func conversionFolders() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: tempRoot.path).filter { $0.hasPrefix("VideoSplitterConversion-") || $0.hasPrefix("VideoSplitterProcess-") })
        }
        let before = try conversionFolders()
        var legacy: VideoInfo?
        for codec in ["flv", "libx264"] {
            let flv = root.appendingPathComponent("test '\(codec)' $ video.FLV")
            _ = try await VideoTools.run("ffmpeg", arguments: ["-v", "error", "-nostdin", "-i", source.path,
                "-c:v", codec, "-c:a", codec == "flv" ? "libmp3lame" : "aac", "-f", "flv", flv.path])
            let info = try await SplitEngine.inspect(flv)
            precondition(info.needsConversion && abs(info.duration - 5) < 0.2)
            if codec == "flv" { legacy = info }
            let engine = SplitEngine()
            try await engine.split(video: info, seconds: 2, destination: root)
            precondition(engine.outputFiles.count == 3)
            for (index, output) in engine.outputFiles.enumerated() {
                let asset = AVURLAsset(url: output)
                let duration = try await asset.load(.duration).seconds
                precondition(abs(duration - (index == 2 ? 1 : 2)) < 0.2)
                let audio = try await asset.loadTracks(withMediaType: .audio)
                precondition(audio.count == 1)
                _ = try await AVAssetImageGenerator(asset: asset).image(at: .zero)
            }
            precondition(FileManager.default.fileExists(atPath: flv.path))
            if CommandLine.arguments.contains("--keep-sample") && codec == "flv" {
                let sample = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/Sample.FLV")
                try? FileManager.default.removeItem(at: sample)
                try FileManager.default.copyItem(at: flv, to: sample)
            }
            print("PASS: \(codec) FLV → MP4 → three playable clips with audio")
        }
        let silent = root.appendingPathComponent("silent.flv")
        _ = try await VideoTools.run("ffmpeg", arguments: ["-v", "error", "-nostdin", "-i", source.path, "-an", "-c:v", "flv", silent.path])
        let silentInfo = try await SplitEngine.inspect(silent)
        let silentEngine = SplitEngine()
        try await silentEngine.split(video: silentInfo, seconds: 1200, destination: root)
        precondition(silentEngine.outputFiles.count == 1)
        _ = try await SplitEngine.inspect(silentEngine.outputFiles[0])
        let cancelled = SplitEngine()
        cancelled.start(video: legacy!, minutes: 1, destination: root)
        while cancelled.isRunning && cancelled.outputFolder == nil { try await Task.sleep(for: .milliseconds(1)) }
        precondition(cancelled.status == "Converting FLV to MP4…")
        cancelled.cancel()
        while cancelled.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        precondition(cancelled.status == "Cancelled" && cancelled.outputFiles.isEmpty)
        let after = try conversionFolders()
        precondition(after == before, "Temporary conversion files leaked")
        let bad = root.appendingPathComponent("broken.flv")
        try Data("bad flv".utf8).write(to: bad)
        do { _ = try await SplitEngine.inspect(bad); fatalError("Accepted broken FLV") } catch {}
        print("PASS: silent FLV, uppercase extension, paths with punctuation, conversion cancellation and cleanup, corrupt FLV")
    }

    static func createVideo(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320, AVVideoHeightKey: 180
        ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<150 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 320, 180, kCVPixelFormatType_32ARGB, nil, &buffer)
            let pixel = buffer!
            CVPixelBufferLockBaseAddress(pixel, [])
            memset(CVPixelBufferGetBaseAddress(pixel), Int32(frame % 255), CVPixelBufferGetDataSize(pixel))
            CVPixelBufferUnlockBaseAddress(pixel, [])
            guard adapter.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)) else { throw writer.error! }
        }
        writer.endSession(atSourceTime: CMTime(value: 5, timescale: 1))
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        if let error = writer.error { throw error }
        // Add a PCM sine-wave audio track via a WAV file and a composition.
        let wav = url.deletingPathExtension().appendingPathExtension("wav")
        var pcm = Data()
        func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        let samples = 44100 * 5
        pcm.append(Data("RIFF".utf8)); append(UInt32(36 + samples * 2), to: &pcm)
        pcm.append(Data("WAVEfmt ".utf8)); append(UInt32(16), to: &pcm)
        append(UInt16(1), to: &pcm); append(UInt16(1), to: &pcm)
        append(UInt32(44100), to: &pcm); append(UInt32(88200), to: &pcm)
        append(UInt16(2), to: &pcm); append(UInt16(16), to: &pcm)
        pcm.append(Data("data".utf8)); append(UInt32(samples * 2), to: &pcm)
        for sample in 0..<samples { append(Int16(sin(Double(sample) * 440 * 2 * .pi / 44100) * 4000), to: &pcm) }
        try pcm.write(to: wav)
        let composition = AVMutableComposition()
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 5, timescale: 1))
        let videoAsset = AVURLAsset(url: url)
        let audioAsset = AVURLAsset(url: wav)
        let video = try await videoAsset.loadTracks(withMediaType: .video).first!
        let audio = try await audioAsset.loadTracks(withMediaType: .audio).first!
        try composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: video, at: .zero)
        try composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: audio, at: .zero)
        let withAudio = url.deletingPathExtension().appendingPathExtension("audio.mp4")
        let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
        try await export.export(to: withAudio, as: .mp4)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: withAudio, to: url)
    }
}
