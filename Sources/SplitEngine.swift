import Foundation
import AVFoundation
import Combine

struct VideoInfo {
    let url: URL
    let duration: Double
    let size: Int64
    var needsConversion: Bool { url.pathExtension.lowercased() == "flv" }
}

struct VideoChunk: Identifiable {
    let id: Int
    let start: Double
    let duration: Double
}

enum SplitError: LocalizedError {
    case invalidVideo, invalidLength, unsupportedExport, tooManyChunks
    var errorDescription: String? {
        switch self {
        case .invalidVideo: return "This file doesn’t contain a readable video. Choose another video file."
        case .invalidLength: return "Enter a chunk length greater than zero."
        case .unsupportedExport: return "This video cannot be exported as MP4 by macOS. Try a MOV or MP4 source."
        case .tooManyChunks: return "This would create more than 10,000 clips. Choose a longer chunk length."
        }
    }
}

func makeChunks(duration: Double, seconds: Double) throws -> [VideoChunk] {
    guard duration.isFinite, duration > 0 else { throw SplitError.invalidVideo }
    guard seconds.isFinite, seconds > 0 else { throw SplitError.invalidLength }
    let count = ceil(duration / seconds)
    guard count <= 10_000 else { throw SplitError.tooManyChunks }
    return (0..<Int(count)).map { index in
        VideoChunk(id: index + 1, start: Double(index) * seconds,
                   duration: min(seconds, duration - Double(index) * seconds))
    }
}

func timeLabel(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "—" }
    let value = Int(seconds.rounded())
    return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
        : String(format: "%d:%02d", value / 60, value % 60)
}

@MainActor
final class SplitEngine: ObservableObject {
    @Published var isRunning = false
    @Published var progress = 0.0
    @Published var status = "Ready when you are"
    @Published var outputFiles: [URL] = []
    @Published var outputFolder: URL?
    @Published var errorMessage: String?
    private var work: Task<Void, Never>?

    static func inspect(_ url: URL) async throws -> VideoInfo {
        if url.pathExtension.lowercased() == "flv" { return try await VideoTools.inspectFLV(url) }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard duration.isFinite, duration > 0, !tracks.isEmpty else { throw SplitError.invalidVideo }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return VideoInfo(url: url, duration: duration, size: Int64(size))
    }

    func start(video: VideoInfo, minutes: Double, destination: URL) {
        guard !isRunning else { return }
        isRunning = true
        progress = 0
        outputFiles = []
        outputFolder = nil
        errorMessage = nil
        status = "Preparing your clips…"
        work = Task {
            defer { isRunning = false; work = nil }
            do {
                try await split(video: video, seconds: minutes * 60, destination: destination)
                status = "Done · \(outputFiles.count) \(outputFiles.count == 1 ? "clip" : "clips") saved"
                progress = 1
            } catch {
                if Task.isCancelled {
                    status = outputFiles.isEmpty ? "Cancelled" : "Cancelled · \(outputFiles.count) completed clips kept"
                } else {
                    errorMessage = error.localizedDescription
                    status = "Couldn’t finish splitting"
                }
            }
        }
    }

    func cancel() { work?.cancel() }

    // Each run gets its own directory. Completed clips survive cancellation; partial clips are removed.
    func split(video: VideoInfo, seconds: Double, destination: URL) async throws {
        let chunks = try makeChunks(duration: video.duration, seconds: seconds)
        try Task.checkCancellation()
        let stem = video.url.deletingPathExtension().lastPathComponent
        let safeStem = String(stem.prefix(100))
        let folder = destination.appendingPathComponent("\(safeStem) - Clips \(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        outputFolder = folder
        var sourceURL = video.url
        var conversionFolder: URL?
        defer { if let conversionFolder { try? FileManager.default.removeItem(at: conversionFolder) } }
        let conversionWeight = video.needsConversion ? 0.4 : 0.0
        if video.needsConversion {
            status = "Converting FLV to MP4…"
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("VideoSplitterConversion-\(UUID())")
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
            conversionFolder = temporary
            sourceURL = temporary.appendingPathComponent("Converted.mp4")
            try await VideoTools.convertFLV(video.url, to: sourceURL) { seconds in
                self.progress = min(conversionWeight, max(0, seconds / video.duration * conversionWeight))
            }
            try Task.checkCancellation()
            progress = conversionWeight
        }
        let asset = AVURLAsset(url: sourceURL)
        for chunk in chunks {
            try Task.checkCancellation()
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality),
                  exporter.supportedFileTypes.contains(.mp4) else { throw SplitError.unsupportedExport }
            let filename = String(format: "%@ - Part %03d.mp4", safeStem, chunk.id)
            let output = folder.appendingPathComponent(filename)
            exporter.timeRange = CMTimeRange(start: CMTime(seconds: chunk.start, preferredTimescale: 600_000),
                                            duration: CMTime(seconds: chunk.duration, preferredTimescale: 600_000))
            exporter.shouldOptimizeForNetworkUse = true
            status = "Saving clip \(chunk.id) of \(chunks.count)…"
            let monitor = Task { @MainActor in
                for await state in exporter.states(updateInterval: 0.25) {
                    if case .exporting(let value) = state {
                        progress = conversionWeight + (1 - conversionWeight) * (Double(chunk.id - 1) + value.fractionCompleted) / Double(chunks.count)
                    }
                    if Task.isCancelled { break }
                }
            }
            do {
                try await exporter.export(to: output, as: .mp4)
                monitor.cancel()
                outputFiles.append(output)
                progress = conversionWeight + (1 - conversionWeight) * Double(chunk.id) / Double(chunks.count)
            } catch {
                monitor.cancel()
                try? FileManager.default.removeItem(at: output)
                throw error
            }
        }
    }
}
