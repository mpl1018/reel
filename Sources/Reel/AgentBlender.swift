import Foundation

// Metal isn't available in the Codex command sandbox. Reel owns a separate
// data-only Blender renderer, like the existing numeric layer renderer.
// Snapshot the allowed files BEFORE starting Codex. Never accept a command,
// executable, script or new Blender file from the request.
final class AgentBlender {
  private let job: URL
  private let scratch: URL
  private var scenes = [String: URL]()
  private var seen = Set<String>()
  private let fm = FileManager.default
  init(job: URL, scratch: URL, root: URL? = nil) throws {
    self.job = job
    self.scratch = scratch
    try fm.createDirectory(
      at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    for name in ["Media", "Sources"] {
      let dir = (root ?? job).appendingPathComponent(name)
      if fm.fileExists(atPath: dir.path) { try SharedWorkspace.checkDirectory(dir) }
      guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else {
        continue
      }
      // Snapshot textures only if this project actually contains a Blender scene.
      var copied = false
      for case let file as URL in enumerator where file.pathExtension.lowercased() == "blend" {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false else { continue }
        let root = dir.resolvingSymlinksInPath().path + "/"
        let path = file.resolvingSymlinksInPath().path
        guard path.hasPrefix(root) else { continue }
        let relative = name + "/" + String(path.dropFirst(root.count))
        if name == "Sources" {
          if !copied {
            try fm.copyItem(at: dir, to: scratch.appendingPathComponent(name))
            copied = true
          }
          scenes[relative] = scratch.appendingPathComponent(relative)
        } else {
          let copy = scratch.appendingPathComponent(UUID().uuidString + ".blend")
          try fm.copyItem(at: file, to: copy)
          scenes[relative] = copy
        }
      }
    }
  }

  static let instructions = """

    For Blender use Reel’s native Metal renderer ONLY. The CLI shell cannot start Blender. From the request root atomically write BlenderRequest.json with a new alphanumeric id (max 32 chars) and wait for Blender-<id>/result.json. Each request starts from the original linked scene; include all edits in your final request.
    Example: {"id":"check1","scene":"Sources/ship.blend","frames":[20,21],"inspect":["Wing","Deck"],"relativeTo":"Deck","edits":[{"object":"Wing","frame":20,"offset":[0,0,1]}],"render":false}
    Fields except id and scene are optional. No frames lists object names, types and parents. Use up to 360 one-based scene frames. samples[frame][name] contains world matrix and evaluated mesh bounds [minXYZ,maxXYZ] including children, world space or relativeTo object coordinates. Each edit adds offset in parent coordinates, rotate (Euler radians) or multiplies scale for a single frame, against the original animation. Key every frame of the affected shot including zero changes at boundaries to avoid drift. Edits produce Updated.blend inside the response directory. For raycasting against one object and its children also supply rayObject and rays keyed by frame string, each value a list of [worldOriginXYZ,worldDirectionXYZ] pairs; samples[frame].hits gives nearest world XYZ or null in order. With render:true, the same response directory will contain 4-digit frame PNGs, e.g. 0020.png, using samples:11 by default. Allow time for rendering. Move files needed for Tracks.json to the job root. Do not execute Blender scripts via the shell.
    """

  func poll(report: @escaping Report) async throws {
    let file = job.appendingPathComponent("BlenderRequest.json")
    guard
      let info = try? file.resourceValues(forKeys: [
        .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey,
      ]),
      info.isRegularFile == true, info.isSymbolicLink == false,
      (info.fileSize ?? Int.max) < 4_000_000,
      let data = try? Data(contentsOf: file),
      let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let id = request["id"] as? String, (1...32).contains(id.utf8.count),
      id.utf8.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
      }),
      seen.insert(id).inserted
    else { return }
    let work = scratch.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: work, withIntermediateDirectories: false)
    let result = work.appendingPathComponent("result.json")
    do {
      guard seen.count <= 40, let path = request["scene"] as? String, let scene = scenes[path]
      else {
        throw Problem(
          "Use a linked .blend path. Available: " + scenes.keys.sorted().joined(separator: ", "))
      }
      let blender = "/Applications/Blender.app/Contents/MacOS/Blender"
      var script = Bundle.main.url(forResource: "reel_agent", withExtension: "py")
      #if DEBUG
        if script == nil {
          script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
              "scripts/reel_agent.py")
        }
      #endif
      guard let script, fm.isExecutableFile(atPath: blender) else {
        throw Problem("Install Blender in Applications and rebuild Reel.")
      }
      try data.write(to: work.appendingPathComponent("input.json"))
      let rendering = request["render"] as? Bool == true
      await report(
        .text(rendering ? "Rendering the selected frames in Blender…" : "Inspecting the 3D scene…"))
      let total = (request["frames"] as? [Int])?.count ?? 0
      var done = -1
      try await SceneRender.execute(
        blender,
        [
          "--factory-startup", "-b", "--disable-autoexec", "-t", "7", scene.path,
          "--python-exit-code", "1", "-P", script.path, "--", work.path,
        ], folder: work, timeout: 1200
      ) {
        if rendering {
          let frames =
            (try? self.fm.contentsOfDirectory(atPath: work.path).filter { $0.hasSuffix(".png") })
            ?? []
          if frames.count != done {
            done = frames.count
            let image = frames.max().flatMap {
              SceneRender.thumbnail(file: work.appendingPathComponent($0))
            }
            await report(.phase(.rendering))
            await report(.frames(done, total, image))
          }
        }
      }
      guard fm.fileExists(atPath: result.path) else {
        throw Problem("Blender did not return a result.")
      }
    } catch {
      try Task.checkCancellation()
      try JSONEncoder().encode(["error": error.localizedDescription]).write(to: result)
    }
    try Task.checkCancellation()
    await report(.phase(.agent))
    try fm.moveItem(at: work, to: job.appendingPathComponent("Blender-" + id))
  }
}
