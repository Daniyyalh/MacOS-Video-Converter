import SwiftUI
import AppKit
import UniformTypeIdentifiers

@main
struct VideoSplitterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup {
            SplitterView()
                .frame(minWidth: 700, minHeight: 720)
        }
        .defaultSize(width: 780, height: 820)
        .windowStyle(.hiddenTitleBar)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard SplitterView.activeEngine?.isRunning == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop splitting and quit?"
        alert.informativeText = "Completed clips will stay in your output folder. The current clip will be removed."
        alert.addButton(withTitle: "Keep Splitting")
        alert.addButton(withTitle: "Stop and Quit")
        if alert.runModal() == .alertSecondButtonReturn {
            SplitterView.activeEngine?.cancel()
            Task { @MainActor in
                while SplitterView.activeEngine?.isRunning == true { try? await Task.sleep(for: .milliseconds(100)) }
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        return .terminateCancel
    }
}

struct SplitterView: View {
    @MainActor static weak var activeEngine: SplitEngine?
    @StateObject private var engine = SplitEngine()
    @State private var video: VideoInfo?
    @State private var minutes = "20"
    @State private var destination = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first!
    @State private var isLoading = false
    @State private var targeted = false
    @State private var inputError: String?
    private let accent = Color(red: 0.29, green: 0.35, blue: 0.91)
    private var length: Double { Double(minutes.trimmingCharacters(in: .whitespaces)) ?? 0 }
    private var chunks: [VideoChunk] { (try? makeChunks(duration: video?.duration ?? 0, seconds: length * 60)) ?? [] }
    private var busy: Bool { engine.isRunning || isLoading }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    Image(systemName: "scissors").font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 50, height: 50)
                        .background(accent.gradient, in: RoundedRectangle(cornerRadius: 15))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Video Splitter").font(.system(size: 25, weight: .bold))
                        Text("One long video. Ready-to-upload clips.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label("On your Mac", systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
                }
                videoPicker
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        sectionLabel("1", "Set the length")
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            TextField("20", text: $minutes).textFieldStyle(.plain)
                                .font(.system(size: 34, weight: .semibold, design: .rounded))
                                .frame(width: 105).accessibilityLabel("Chunk length in minutes")
                            Text("minutes / clip").foregroundStyle(.secondary)
                        }
                        HStack(spacing: 6) {
                            ForEach([5, 10, 20, 30], id: \.self) { value in
                                Button("\(value)m") { minutes = String(value) }
                                    .buttonStyle(.bordered).tint(length == Double(value) ? accent : .gray)
                            }
                        }
                        Text("The last clip keeps the remaining video.").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(20).background(.background, in: RoundedRectangle(cornerRadius: 18))
                    VStack(alignment: .leading, spacing: 14) {
                        sectionLabel("2", "Choose a folder")
                        Label(destination.lastPathComponent, systemImage: "folder.fill")
                            .font(.headline).lineLimit(1).help(destination.path)
                        Text(destination.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2).frame(height: 30, alignment: .top)
                        Button("Change folder…", action: chooseDestination).buttonStyle(.bordered)
                        Text("Each run saves to a new subfolder.").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(20).background(.background, in: RoundedRectangle(cornerRadius: 18))
                }.disabled(busy)
                if video != nil && !chunks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("YOUR CLIPS").font(.system(size: 11, weight: .bold)).tracking(1.5).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(chunks.count) MP4 \(chunks.count == 1 ? "file" : "files")").font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(Array(chunks.prefix(4))) { chunk in
                            HStack {
                                Image(systemName: "film").foregroundStyle(accent)
                                Text(String(format: "Part %03d", chunk.id)).fontWeight(.medium)
                                Text("\(timeLabel(chunk.start)) – \(timeLabel(chunk.start + chunk.duration))").foregroundStyle(.secondary)
                                Spacer()
                                Text(timeLabel(chunk.duration)).monospacedDigit().foregroundStyle(.secondary)
                            }.font(.callout)
                        }
                        if chunks.count > 4 { Text("+ \(chunks.count - 4) more clips").font(.caption).foregroundStyle(.secondary) }
                    }.padding(18).background(accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
                }
                if video != nil && chunks.isEmpty {
                    Text(length > 0 ? "Choose a longer chunk length (maximum 10,000 clips)." : "Enter a chunk length greater than zero, in minutes.")
                        .font(.callout).foregroundStyle(.red)
                }
                VStack(spacing: 12) {
                    if engine.isRunning {
                        ProgressView(value: engine.progress).tint(accent)
                        HStack {
                            Text(engine.status)
                            Spacer()
                            Text("\(Int(engine.progress * 100))%").monospacedDigit()
                            Button("Cancel") { engine.cancel() }
                        }.font(.callout)
                    } else {
                        Button {
                            guard let video else { return }
                            engine.start(video: video, minutes: length, destination: destination)
                        } label: {
                            HStack {
                                Image(systemName: "scissors")
                                Text(engine.outputFiles.isEmpty ? (video?.needsConversion == true ? "Convert & split video" : "Split video") : "Split again")
                                if !chunks.isEmpty { Text("· \(chunks.count) \(chunks.count == 1 ? "clip" : "clips")").opacity(0.75) }
                            }.font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        }.buttonStyle(.borderedProminent).tint(accent).disabled(video == nil || chunks.isEmpty || isLoading)
                        if engine.outputFolder != nil {
                            HStack {
                                Label(engine.status, systemImage: engine.progress == 1 ? "checkmark.circle.fill" : "info.circle")
                                    .foregroundStyle(engine.progress == 1 ? .green : .secondary)
                                Spacer()
                                Button("Show in Finder") {
                                    if let folder = engine.outputFolder { NSWorkspace.shared.open(folder) }
                                }
                            }.font(.callout)
                        }
                    }
                    Text(video?.needsConversion == true ? "FLV converts automatically to MP4 before splitting. Processing stays on this Mac." : "Saved as high-quality MP4s. Processing stays on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(30)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(accent)
        .onAppear { Self.activeEngine = engine }
        .alert("Unable to open video", isPresented: Binding(get: { inputError != nil }, set: { if !$0 { inputError = nil } })) {
            Button("OK", role: .cancel) { inputError = nil }
        } message: { Text(inputError ?? "") }
        .alert("Splitting stopped", isPresented: Binding(get: { engine.errorMessage != nil }, set: { if !$0 { engine.errorMessage = nil } })) {
            Button("OK", role: .cancel) { engine.errorMessage = nil }
        } message: { Text((engine.errorMessage ?? "") + (engine.outputFiles.isEmpty ? "" : " Completed clips are still in your output folder.")) }
    }

    private var videoPicker: some View {
        Button(action: chooseVideo) {
            VStack(spacing: 12) {
                Image(systemName: video == nil ? "video.badge.plus" : "film.stack")
                    .font(.system(size: 34, weight: .light)).foregroundStyle(accent)
                if isLoading {
                    ProgressView().controlSize(.small)
                    Text("Reading video…").font(.headline)
                } else if let video {
                    Text(video.url.lastPathComponent).font(.headline).lineLimit(1)
                    Text("\(timeLabel(video.duration))  ·  \(ByteCountFormatter.string(fromByteCount: video.size, countStyle: .file))")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Click or drop a file to choose another video").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Drop your video here").font(.system(size: 19, weight: .semibold))
                    Text("or click to choose a file").foregroundStyle(.secondary)
                    Text("MP4, MOV, M4V, FLV and other macOS-supported videos").font(.caption).foregroundStyle(.tertiary)
                }
            }.frame(maxWidth: .infinity).frame(height: 165).padding(12)
                .background(accent.opacity(targeted ? 0.10 : 0.035), in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(accent.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy)
        .dropDestination(for: URL.self) { urls, _ in
            guard !busy, let url = urls.first, url.isFileURL else { return false }
            load(url)
            return true
        } isTargeted: { targeted = $0 }
    }

    private func sectionLabel(_ number: String, _ title: String) -> some View {
        HStack(spacing: 7) {
            Text(number).font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                .frame(width: 18, height: 18).background(accent.opacity(0.12), in: Circle())
            Text(title).font(.system(size: 13, weight: .semibold))
        }
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .video, UTType(filenameExtension: "flv") ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose video"
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = destination
        panel.prompt = "Save clips here"
        if panel.runModal() == .OK, let url = panel.url { destination = url }
    }

    private func load(_ url: URL) {
        isLoading = true
        Task {
            defer { isLoading = false }
            do { video = try await SplitEngine.inspect(url) }
            catch { inputError = error.localizedDescription }
        }
    }
}
