import Foundation
import Darwin

struct VideoToolError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
enum VideoTools {
    static func executable(_ name: String) throws -> URL {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(architecture)/\(name)")
        let development = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("vendor/\(architecture)/\(name)")
        for url in [bundled, development] where FileManager.default.isExecutableFile(atPath: url.path) { return url }
        throw VideoToolError(message: "The FLV converter is missing. Rebuild or reinstall Video Splitter.")
    }

    // File-backed process output keeps the UI responsive and avoids pipe-buffer deadlocks.
    // Always wait for a cancelled child to exit before removing its temporary output.
    static func run(_ name: String, arguments: [String], progress: ((Double) -> Void)? = nil) async throws -> Data {
        try Task.checkCancellation()
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("VideoSplitterProcess-\(UUID())")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let stdoutURL = temporary.appendingPathComponent("stdout")
        let stderrURL = temporary.appendingPathComponent("stderr")
        FileManager.default.createFile(atPath: stdoutURL.path, contents: nil)
        FileManager.default.createFile(atPath: stderrURL.path, contents: nil)
        let stdout = try FileHandle(forWritingTo: stdoutURL)
        let stderr = try FileHandle(forWritingTo: stderrURL)
        defer { try? stdout.close(); try? stderr.close() }
        let process = Process()
        process.executableURL = try executable(name)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        do {
            while process.isRunning {
                try Task.checkCancellation()
                if let progress {
                    let text = String(decoding: tail(stdoutURL), as: UTF8.self)
                    if let line = text.split(separator: "\n").last(where: { $0.hasPrefix("out_time_us=") }),
                       let micros = Double(line.dropFirst("out_time_us=".count)) {
                        progress(micros / 1_000_000)
                    }
                }
                try await Task.sleep(for: .milliseconds(150))
            }
            try Task.checkCancellation()
        } catch {
            if process.isRunning { process.terminate() }
            let deadline = Date().addingTimeInterval(3)
            while process.isRunning {
                if Date() > deadline { kill(process.processIdentifier, SIGKILL) }
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { continuation.resume() }
                }
            }
            throw error
        }
        guard process.terminationStatus == 0 else {
            let details = String(decoding: tail(stderrURL), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw VideoToolError(message: "Couldn’t read or convert this video. " + String(details.suffix(1800)))
        }
        return try Data(contentsOf: stdoutURL)
    }

    private static func tail(_ url: URL) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > 8192 ? end - 8192 : 0)
        return (try? handle.readToEnd()) ?? Data()
    }

    static func inspectFLV(_ url: URL) async throws -> VideoInfo {
        let data = try await run("ffprobe", arguments: ["-v", "error", "-protocol_whitelist", "file,pipe",
            "-show_entries", "format=duration:stream=codec_type", "-of", "json", "-i", url.path])
        struct Probe: Decodable {
            struct Stream: Decodable { let codec_type: String? }
            struct Format: Decodable { let duration: String? }
            let streams: [Stream]?
            let format: Format?
        }
        let result = try JSONDecoder().decode(Probe.self, from: data)
        guard result.streams?.contains(where: { $0.codec_type == "video" }) == true,
              let text = result.format?.duration, let duration = Double(text), duration.isFinite, duration > 0 else {
            throw SplitError.invalidVideo
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return VideoInfo(url: url, duration: duration, size: Int64(size))
    }

    static func convertFLV(_ source: URL, to destination: URL, progress: @escaping (Double) -> Void) async throws {
        _ = try await run("ffmpeg", arguments: ["-hide_banner", "-loglevel", "error", "-nostdin", "-n",
            "-protocol_whitelist", "file,pipe", "-i", source.path,
            "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn",
            "-c:v", "libx264", "-preset", "fast", "-crf", "18",
            "-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart",
            "-progress", "pipe:1", "-nostats", destination.path], progress: progress)
    }
}
