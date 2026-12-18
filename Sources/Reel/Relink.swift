import AVFoundation
import AppKit
import UniformTypeIdentifiers

extension Project {
  func replacingMedia(_ replacements: [URL: URL]) -> Project {
    var result = self
    result.library = library?.map { replacements[$0] ?? $0 }
    for i in cuts.indices {
      var c = cuts[i]
      for j in c.clips.indices {
        if let url = replacements[c.clips[j].url] { c.clips[j].url = url }
      }
      if let music = c.music, let url = replacements[music] { c.music = url }
      c.extraTracks = c.extraTracks?.map { original in
        var layer = original
        if let url = replacements[layer.url] { layer.url = url }
        return layer
      }
      result.cuts[i] = c
    }
    return result
  }

  func validateMedia(_ url: URL, replacing original: URL) async throws {
    let source = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let video = try await source.loadTracks(withMediaType: .video).first
    let audio = try await source.loadTracks(withMediaType: .audio).first
    let videoRange = try await video?.load(.timeRange)
    let audioRange = try await audio?.load(.timeRange)
    let error = Problem(
      "“\(url.lastPathComponent)” doesn’t match the tracks or timing in this project. Choose the original file."
    )
    guard videoRange != nil || audioRange != nil else { throw error }
    for c in cuts {
      for clip in c.clips where clip.url == original {
        guard let range = videoRange, clip.start >= range.start.seconds - 0.002,
          clip.start + clip.length <= range.end.seconds + 0.002
        else { throw error }
      }
      if c.music == original && audioRange == nil { throw error }
      for layer in c.layers where layer.url == original {
        guard let range = layer.video ? videoRange : audioRange else { throw error }
        let start = layer.sourceIn ?? range.start.seconds
        let needed = min(layer.span ?? 0, max(0, c.duration - layer.at)) * (layer.playbackRate ?? 1)
        guard start >= range.start.seconds - 0.002, start < range.end.seconds,
          start + needed <= range.end.seconds + 0.002
        else { throw error }
      }
    }
  }

  func missingMedia(in files: [URL]) -> [URL] {
    var seen = Set<URL>()
    return files.filter {
      seen.insert($0).inserted && !FileManager.default.fileExists(atPath: $0.path)
    }
  }
}

extension Studio {
  // Stage all replacements. Cancelling even the last picker leaves the original intact.
  func recover(_ original: Project, files: [URL]) async throws -> Project? {
    guard !files.isEmpty else { return original }
    var replacements = [URL: URL]()
    var folder: URL?
    for (index, old) in files.enumerated() {
      try Task.checkCancellation()
      let panel = NSOpenPanel()
      panel.title = "Relink Media · \(index + 1) of \(files.count)"
      panel.message =
        "“\(old.lastPathComponent)” is missing from \(old.deletingLastPathComponent().path).\nChoose the original file to update its location in all versions."
      panel.prompt = "Relink"
      panel.allowedContentTypes = [.movie, .audio]
      panel.directoryURL = folder
      guard panel.runModal() == .OK, let url = panel.url else { return nil }
      try await original.validateMedia(url, replacing: old)
      folder = url.deletingLastPathComponent()
      replacements[old] = url
    }
    let project = original.replacingMedia(replacements)
    try project.validate()
    return project
  }

  func locateMedia() {
    guard canEdit, let p = project else { return }
    let missing = p.missingMedia(in: p.files)
    guard !missing.isEmpty else {
      problem = "All project files are available."
      return
    }
    run("Locating media") { [self] in
      guard let updated = try await recover(p, files: missing) else { return }
      let m = try await Movie.assemble(updated.cut)
      try Task.checkCancellation()
      project = updated
      setMovie(m, cut: updated.cut, at: time)
      save()
    }
  }
}
