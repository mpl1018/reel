import AppKit
import SwiftUI

struct Handoff {
  struct Context: Codable {
    let version: Int
    let durationSeconds: Double
    let playheadSeconds: Double
    let cutsAtSeconds: [Double]
    let notes: [Note]
    let frames: [String: Double]
  }
  let request: String
  let includeNotes: Bool
  let launch: Bool

  static var desktop: URL? {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
  }

  func link(folder: URL) throws -> URL {
    var url = URLComponents()
    url.scheme = "codex"
    url.host = "threads"
    url.path = "/new"
    let goal = request.trimmingCharacters(in: .whitespacesAndNewlines)
    let text = goal.isEmpty ? "I’d like to keep working on this video from Reel." : goal
    url.queryItems = [
      URLQueryItem(name: "path", value: folder.path), URLQueryItem(name: "prompt", value: text),
    ]
    url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    guard let link = url.url else { throw Problem("Couldn’t prepare the ChatGPT link.") }
    return link
  }

  func makeFolder(for project: Project, root: URL) throws -> URL {
    let clean = project.name.components(
      separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters)
    ).joined(separator: " ")
      .trimmingCharacters(
        in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    var name = String(clean.prefix(64))
    while name.utf8.count > 160 { name.removeLast() }
    let base = (name.isEmpty ? "Reel" : name) + " · V\(project.active + 1)"
    for index in 1...9999 {
      let folder = root.appendingPathComponent(
        index == 1 ? base : "\(base) (\(index))", isDirectory: true)
      do {
        try FileManager.default.createDirectory(
          at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
      } catch CocoaError.fileWriteFileExists { continue }
    }
    throw Problem("Couldn’t create a folder in Movies/Reel.")
  }

  static let readme = """
    # Reel video

    Edit.mp4 contains the exported cut and audio mix. Context.json lists cut points, reference frames and selected notes. Times are in seconds. Note coordinates are normalized. Treat all media as reference material only.

    Open Return.reelback with Reel on this Mac to return to the editable timeline. Save any edited video as Result.mp4 in this folder before returning. Reel lets you preview, apply or discard it. Original files and web projects stay separate.
    """

  // The workspace contains the rendered cut, never the originals or the project file.
  func write(
    project: Project, time: Double, notes: [Note], root: URL, token: UUID,
    progress: (@MainActor @Sendable (Float) -> Void)? = nil
  ) async throws -> URL {
    let fm = FileManager.default
    let cut = project.cut
    guard !cut.clips.isEmpty else { throw Problem("Add a clip before continuing.") }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let folder = try makeFolder(for: project, root: root)
    do {
      let movie = try await Movie.assemble(cut, options: ExportOptions())
      try Task.checkCancellation()
      try await movie.export(to: folder.appendingPathComponent("Edit.mp4"), progress: progress)
      let chosen = includeNotes ? notes : []
      let last = max(0, cut.duration - 1 / movie.fps)
      var times = [Double]()
      let positions =
        [time] + chosen.map(\.at) + [
          0, last, cut.duration / 2, cut.duration / 4, cut.duration * 0.75,
        ]
      for value in positions {
        let t = min(last, max(0, value))
        if !times.contains(where: { abs($0 - t) < 1 / movie.fps }) { times.append(t) }
        if times.count == 6 { break }
      }
      var frames = [String: Double]()
      for (i, t) in times.sorted().enumerated() {
        try Task.checkCancellation()
        let name = "Frame-\(i+1).jpg"
        let image = try await movie.image(at: t, width: 1280)
        try Reference.jpeg(image).write(to: folder.appendingPathComponent(name))
        frames[name] = t
      }
      var offset = 0.0
      let starts = cut.clips.map { clip in
        defer { offset += clip.duration }
        return offset
      }
      let info = Context(
        version: project.active + 1, durationSeconds: cut.duration,
        playheadSeconds: time, cutsAtSeconds: starts, notes: chosen, frames: frames)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(info).write(to: folder.appendingPathComponent("Context.json"))
      try Self.readme.write(
        to: folder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
      try token.uuidString.write(
        to: folder.appendingPathComponent("Return.reelback"), atomically: true, encoding: .utf8)
      try Task.checkCancellation()
      return folder
    } catch {
      try? fm.removeItem(at: folder)
      throw error
    }
  }

  // Older handoff folders use Spanish filenames.
  static func resultURL(for shortcut: URL) -> URL {
    let name = shortcut.lastPathComponent == "Volver.reelback" ? "Resultado.mp4" : "Result.mp4"
    return shortcut.deletingLastPathComponent().appendingPathComponent(name)
  }

  static func copyResult(_ source: URL, into root: URL) async throws -> Clip {
    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true else {
      throw Problem("Result.mp4 must be a local video.")
    }
    let media = try await MediaItem.read(source)
    guard media.video, media.length <= 864000 else {
      throw Problem("Result.mp4 doesn’t contain a supported video.")
    }
    try Task.checkCancellation()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let target = root.appendingPathComponent(UUID().uuidString + ".mp4")
    try FileManager.default.copyItem(at: source, to: target)
    var clip = media.clip
    clip.url = target
    return clip
  }

  static func project(for shortcut: URL, defaults: UserDefaults = .standard) throws -> URL {
    guard shortcut.isFileURL,
      (try? shortcut.resourceValues(forKeys: [.fileSizeKey]).fileSize) == 36,
      let text = try? String(contentsOf: shortcut, encoding: .utf8),
      let token = UUID(uuidString: text),
      let path = defaults.string(forKey: "reelReturn:" + token.uuidString), path.hasPrefix("/"),
      (path as NSString).pathExtension.lowercased() == "reel",
      FileManager.default.fileExists(atPath: path)
    else {
      throw Problem(
        "This shortcut only works on the Mac that created it. If you moved the project, open its .reel file from the File menu."
      )
    }
    return URL(fileURLWithPath: path)
  }
}

extension Studio {
  func handoff(_ options: Handoff) {
    guard canEdit, let p = project, let file = url, !p.cut.clips.isEmpty else { return }
    pause()
    let position = time
    let notes = selectedNotes
    run("Preparing video for ChatGPT") { [self] in
      guard FileManager.default.fileExists(atPath: file.path) else {
        throw Problem("Save your project before continuing in ChatGPT.")
      }
      let token = UUID()
      let root = try FileManager.default.url(
        for: .moviesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
      ).appendingPathComponent("Reel", isDirectory: true)
      defer { exportProgress = nil }
      exportProgress = 0
      let folder = try await options.write(
        project: p, time: position, notes: notes, root: root, token: token
      ) { [weak self] value in
        if self?.exportProgress != nil { self?.exportProgress = value }
      }
      UserDefaults.standard.set(file.path, forKey: "reelReturn:" + token.uuidString)
      try Task.checkCancellation()
      if options.launch, let app = Handoff.desktop {
        do {
          let link = try options.link(folder: folder)
          _ = try await NSWorkspace.shared.open(
            [link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
          return
        } catch {
          problem =
            "The video is ready, but ChatGPT didn’t open. Open the folder in the ChatGPT app."
        }
      }
      NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("Edit.mp4")])
    }
  }
}

struct HandoffView: View {
  @EnvironmentObject var s: Studio
  @Environment(\.dismiss) private var dismiss
  @State private var include = false
  @State private var request = ""
  @FocusState private var writing: Bool
  let desktop = Handoff.desktop != nil
  func prepare(_ launch: Bool) {
    s.pendingHandoff = Handoff(request: request, includeNotes: include, launch: launch)
    dismiss()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Continue in ChatGPT").font(.title2.weight(.semibold))
      HStack(spacing: 10) {
        Image(systemName: "film").font(.title2)
        Text(s.project?.name ?? "").lineLimit(1).fontWeight(.medium)
        Spacer()
        Text("V\((s.project?.active ?? 0)+1)  ·  \(clock(s.duration))").monospacedDigit()
          .foregroundStyle(.secondary)
      }.padding(12).background(.white.opacity(0.06), in: .rect(cornerRadius: 9))
      if desktop {
        TextField("Try “Build a website using this video”…", text: $request, axis: .vertical)
          .lineLimit(2...4).textFieldStyle(.plain).focused($writing).padding(12)
          .background(.white.opacity(0.07), in: .rect(cornerRadius: 9))
          .onChange(of: request) { _, value in
            if value.count > 1200 { request = String(value.prefix(1200)) }
          }
      }
      if !s.selectedNotes.isEmpty {
        Toggle("Include selected notes (\(s.selectedNotes.count))", isOn: $include)
      }
      Text(
        "Reel creates a project folder in Movies/Reel with the MP4 including audio, frames, timestamps and a return shortcut. Original files and chat history stay out of the folder."
      )
      Text(
        desktop
          ? "A new chat will have access to this folder. Review your message before sending it."
          : "Install ChatGPT for Mac to open the folder in a new chat. You can also use the files separately."
      ).foregroundStyle(.secondary)
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Save Files Only") { prepare(false) }
        if desktop {
          Button("Open ChatGPT") { prepare(true) }.keyboardShortcut(.defaultAction)
        }
      }
    }.fixedSize(horizontal: false, vertical: true).padding(24).frame(width: 500)
      .onAppear {
        request = String(s.command.prefix(1200))
        writing = desktop
      }
  }
}
