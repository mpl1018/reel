import Foundation

extension Handoff {
  struct TrackList: Codable {
    struct Entry: Codable {
      let file: String
      var at: Double?
      var gain: Double?
      var sourceIn: Double?
      var span: Double?
      var replace: UUID?
      var scene: String?
    }
    let cutID: UUID
    let tracks: [Entry]
  }

  static let trackInstructions =
    trackFormat + """

      Open Return.reelback to preview. Tracks.json takes precedence over Result.mp4. For a flattened edit, use only Result.mp4.
      """

  static let trackFormat = """

    ## Editable tracks

    To send independent music, voices, effects or transparent video layers back to Reel, put the new media directly beside Tracks.json. Write Tracks.json last, using the active cutID from Project.reel when available, otherwise from Context.json and only simple filenames. For example:

        {"cutID":"<active cut UUID>","tracks":[{"file":"music.wav","at":0,"gain":0.5},{"file":"ship.mov","at":2.5}]}

    Optional sourceIn and span are seconds. Gain is 0 to 1. Add "replace" with an existing extraTracks layer UUID to replace just that layer. Keep the underlying cut intact. Use unflattened audio stems and transparent MOV overlays.
    """

  // Untrusted return manifests describe media only. Never open a returned
  // project as the user's original or follow paths outside the handoff folder.
  static func importTracks(_ manifest: URL, onto cut: Cut, root: URL) async throws -> (Cut, URL) {
    let fm = FileManager.default
    let info = try manifest.resourceValues(forKeys: [
      .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
    ])
    guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
      size <= 131072
    else { throw Problem("Invalid Tracks.json file.") }
    let list = try JSONDecoder().decode(TrackList.self, from: Data(contentsOf: manifest))
    guard list.cutID == cut.id else {
      throw Problem("These tracks belong to a different version. Switch back to that version to review them.")
    }
    guard (1...64).contains(list.tracks.count) else { throw Problem("Return 1 to 64 tracks.") }
    let dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var next = cut
    var replaced = Set<UUID>()
    var copied = [String: MediaItem]()
    do {
      for entry in list.tracks {
        try Task.checkCancellation()
        let name = entry.file
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
          !name.contains("\\"), !name.utf8.contains(0),
          ["mov", "mp4", "m4v", "wav", "aiff", "aif", "m4a", "caf", "mp3"].contains(
            (name as NSString).pathExtension.lowercased())
        else { throw Problem("Put each returned media file directly beside Tracks.json.") }
        let item: MediaItem
        if let prior = copied[name] {
          item = prior
        } else {
          let source = manifest.deletingLastPathComponent().appendingPathComponent(name)
          let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
          guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw Problem("A returned track must be a regular media file.")
          }
          let target = dir.appendingPathComponent(name)
          try fm.copyItem(at: source, to: target)
          guard try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
          else { throw Problem("Linked tracks are unsupported.") }
          item = try await MediaItem.read(target)
          copied[name] = item
        }
        let previous = cut.layers.first { $0.id == entry.replace }
        let at = entry.at ?? previous?.at ?? 0
        let gain = entry.gain ?? previous?.gain ?? 1
        let start = entry.sourceIn ?? item.start
        let remaining = item.start + item.length - start
        guard at >= 0, at < cut.duration, (0...1).contains(gain),
          start >= item.start, remaining > 0.00001,
          entry.span.map({ $0 > 0 && $0 <= remaining + 0.002 }) ?? true
        else { throw Problem("Check the timing and gain for " + name) }
        var layer = LayerTrack(
          url: item.url, video: item.video, at: at, gain: gain,
          sourceIn: entry.sourceIn, span: entry.span)
        if let scene = entry.scene {
          guard item.video, !scene.hasPrefix("."), !scene.contains("/"), !scene.contains(":"),
            !scene.contains("\\"), !scene.utf8.contains(0), scene.lowercased().hasSuffix(".blend")
          else { throw Problem("Expected a Blender file next to the returned track.") }
          let src = manifest.deletingLastPathComponent().appendingPathComponent(scene)
          let values = try src.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
          ])
          guard values.isRegularFile == true, values.isSymbolicLink == false,
            let size = values.fileSize, size > 0, size < 4_000_000_000
          else { throw Problem("Invalid Blender scene.") }
          let dest = item.url.deletingPathExtension().appendingPathExtension("blend")
          try fm.copyItem(at: src, to: dest)
          layer.linkedScene = true
        }
        if let id = entry.replace {
          guard let k = cut.layers.firstIndex(where: { $0.id == id }),
            cut.layers[k].video == item.video, replaced.insert(id).inserted
          else { throw Problem("Invalid replacement track in Tracks.json.") }
          layer.id = id
          next.layers[k] = layer
        } else {
          next.layers.append(layer)
        }
      }
      try Project(name: "Return", cuts: [next]).validate()
      try Task.checkCancellation()
      return (next, dir)
    } catch {
      try? fm.removeItem(at: dir)
      throw error
    }
  }
}
