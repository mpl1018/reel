import AVFoundation
import Foundation
import ImageIO

// Only numeric transforms, basic shapes and colors cross the model/renderer boundary.
struct Part: Codable, Equatable {
  enum Shape: String, Codable { case box, sphere, cone, cylinder }
  let shape: Shape
  let center: [Double]
  let radii: [Double]
  let angles: [Double]?
  let color: String
  var valid: Bool {
    center.count == 3 && center.allSatisfy { (-10...10).contains($0) }
      && radii.count == 3 && radii.allSatisfy { (0.001...10).contains($0) }
      && (angles.map { a in a.count == 3 && a.allSatisfy { (-360...360).contains($0) } } ?? true)
      && color.range(of: "^#[A-Fa-f0-9]{6}$", options: .regularExpression) != nil
      && color.utf8.count == 7
  }
}
enum SceneRender {
  static func source(_ c: Cut) -> Int? {
    guard let clip = c.clips.first,
      c.clips.allSatisfy({
        $0.url == clip.url && $0.sceneVersion == clip.sceneVersion && $0.parts == clip.parts
          && $0.motion == clip.motion
      })
    else { return nil }
    if let v = clip.sceneVersion, [1, 2].contains(v), clip.parts?.allSatisfy(\.valid) == true {
      return v
    }
    for v in [1, 2] {
      if let url = Bundle.main.url(forResource: "v\(v)", withExtension: "mp4"),
        url.standardizedFileURL == clip.url.standardizedFileURL
      {
        return v
      }
    }
    return nil
  }
  static func validate(_ parts: [Part]) throws {
    guard (1...72).contains(parts.count), parts.allSatisfy(\.valid) else {
      throw Problem("Invalid scene. Try a simpler request.")
    }
  }
  static func instruction(_ cut: Cut) -> String {
    guard source(cut) != nil else {
      return "No editable 3D source. Never output object3D, effects, or extend."
    }
    var object = "red surfboard"
    if let parts = cut.clips[0].parts, !parts.isEmpty, let data = try? JSONEncoder().encode(parts) {
      object = String(decoding: data, as: UTF8.self)
    }
    let existing =
      (try? Motion.timeline(cut).events.map { "\($0.kind.rawValue) at \($0.time)s" }.joined(
        separator: ", ")) ?? ""
    return """
      TIMED 3D EFFECTS ENABLED. This is one editable scene, even after cuts. Existing effects: [\(existing)]. For events on the timeline keep actions:[] and include top-level "effects" (one entry per effect), not a new object. "strike" = lightning + thunder sound + shatter the actual object. "burst" = shatter alone. "lightning" = lightning and thunder without breaking. "sun" = a rising sun. One per kind, use strike alone for a destructive bolt. Always preserve the current object for these effects. Use {"kind":"strike","note":1} for an event attached to note 1. Its timestamp is resolved by Reel. Without a note use target in timeline seconds. Set remove:true to remove an existing effect, otherwise the same kind is rescheduled. For an effect at the very end or a request for more time with an effect, use top-level "extend" (0 to 3 extra seconds, e.g. 1.33333), never split or speed. Allow at least 1 s after the last new effect. Example for two attached notes requesting a destructive thunderbolt and a sunrise: {"reply":"Lightning will shatter the object at the first marker. The sun will rise at the second.","actions":[],"effects":[{"kind":"strike","note":1},{"kind":"sun","note":2}],"extend":1.33333}. Use only when requested. Preserve all unrelated effects by omitting them.
      SPECIAL CAPABILITY: this clip has an editable Blender scene. The spinning object on the RIGHT is \(object). For requests to change or replace this object (including questions phrased as requests), actually design the requested 3D model. Keep actions empty and add a top-level object3D array to your JSON alongside reply and actions. Each part is {"shape":"sphere","center":[x,y,z],"radii":[rx,ry,rz],"angles":[0,0,0],"color":"#RRGGBB"}. Use 6-40 detailed and overlapping solids to make one polished cohesive stylized toy. Only sphere (ellipsoid), box, cone, cylinder. Z up, X right, Y depth, viewer from negative Y, cones point up; angles XYZ degrees. Show the subject in side profile facing +X. Make both sides detailed as it turns. Center around origin, full object about 3 units wide. Positive half-sizes. Frame fitting, rotation, lights and title are automatic. This changes the whole shot. For ordinary edits omit object3D.
      """
  }
  static func execute(
    _ path: String, _ args: [String], folder: URL, timeout: Double, poll: () async -> Void = {}
  )
    async throws
  {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    process.currentDirectoryURL = folder
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try Task.checkCancellation()
    try process.run()
    let deadline = Date().addingTimeInterval(timeout)
    do {
      while process.isRunning {
        guard Date() < deadline else { throw Problem("Rendering timed out.") }
        await poll()
        try await Task.sleep(for: .milliseconds(200))
      }
    } catch {
      if process.isRunning { process.terminate() }
      process.waitUntilExit()
      throw error
    }
    try Task.checkCancellation()
    guard process.terminationStatus == 0 else {
      throw Problem("The 3D process failed. Your original edit is unchanged.")
    }
  }
  // Called off the main actor only after Blender has finished writing the PNG.
  static func thumbnail(in dir: URL, frame: Int) -> CGImage? {
    thumbnail(file: dir.appendingPathComponent(String(format: "%03d.png", frame)))
  }
  static func thumbnail(file path: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(path as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      source, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: 240,
        kCGImageSourceShouldCacheImmediately: true,
      ] as CFDictionary)
  }
  // Decoding an unchanged prefix is much faster than tracing it again.
  // Cache failure is harmless. Blender renders every missing frame.
  private static func reusePrefix(
    _ plan: ScenePlan, on cut: Cut, in dir: URL, report: @escaping Report
  ) async throws -> Int {
    guard let first = cut.clips.first, first.parts == plan.parts,
      first.motion?.events.isEmpty != false,
      let stop = plan.motion.events.map(\.frame).min(), stop > 0
    else { return 0 }
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: first.url))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    var count = 0
    for i in 0..<stop {
      try Task.checkCancellation()
      let t = Double(i) / 24
      let k = cut.index(t)
      let clip = cut.clips[k]
      let frame = Int(
        ((clip.start + (t - cut.offset(k)) * clip.speed) * 24 + 0.00001).rounded(.down))
      let at = CMTime(value: Int64(frame), timescale: 24)
      let file = dir.appendingPathComponent(String(format: "%03d.png", i + 1))
      guard let image = try? await generator.image(at: at).image,
        image.width == 960, image.height == 540,
        let destination = CGImageDestinationCreateWithURL(
          file as CFURL, "public.png" as CFString, 1, nil)
      else { break }
      CGImageDestinationAddImage(destination, image, nil)
      guard CGImageDestinationFinalize(destination) else {
        try? FileManager.default.removeItem(at: file)
        break
      }
      count += 1
      if count % 8 == 0 || count == stop {
        let thumb = thumbnail(in: dir, frame: count)
        await report(.frames(count, plan.motion.frames.count, thumb))
      }
    }
    return count
  }
  static func render(_ plan: ScenePlan, on cut: Cut, draft: Bool = false, report: @escaping Report)
    async throws -> Cut
  {
    if !plan.parts.isEmpty { try validate(plan.parts) }
    guard let v = source(cut), v == plan.version, plan.motion.valid,
      let scene = Bundle.main.url(forResource: "v\(v)", withExtension: "blend"),
      let program = Bundle.main.url(forResource: "reel_scene", withExtension: "py")
    else { throw Problem("Couldn’t find the editable Low Tide scene.") }
    let fm = FileManager.default
    let blender = "/Applications/Blender.app/Contents/MacOS/Blender"
    guard fm.isExecutableFile(atPath: blender),
      let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: {
        fm.isExecutableFile(atPath: $0)
      })
    else {
      throw Problem("Install Blender 5 and FFmpeg to edit the object in Low Tide.")
    }
    let dir = URL.applicationSupportDirectory.appendingPathComponent(
      "Reel/Scenes/" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let total = plan.motion.frames.count
    var finished = false
    defer {
      if !finished {
        try? fm.removeItem(at: dir)
      } else {
        for i in 1...total {
          try? fm.removeItem(at: dir.appendingPathComponent(String(format: "%03d.png", i)))
        }
      }
    }
    try JSONEncoder().encode(plan.motion).write(to: dir.appendingPathComponent("motion.json"))
    try JSONEncoder().encode(plan.parts).write(to: dir.appendingPathComponent("object.json"))
    let progress = dir.appendingPathComponent("progress")
    await report(.phase(.rendering))
    await report(.frames(0, total, nil))
    var last = 0
    if draft {
      try Data().write(to: dir.appendingPathComponent("draft"))
    } else {
      last = try await reusePrefix(plan, on: cut, in: dir, report: report)
    }
    try await execute(
      blender,
      [
        "-b", "--factory-startup", "--disable-autoexec", scene.path, "-t", "6",
        "--python-exit-code", "1", "-P", program.path, "--", dir.path,
      ], folder: dir, timeout: max(420, Double(total) * 6)
    ) {
      if let value = try? String(contentsOf: progress, encoding: .utf8),
        let count = Int(value), count > last, count <= total
      {
        last = count
        let image = thumbnail(in: dir, frame: count)
        await report(.frames(count, total, image))
      }
    }
    guard try String(contentsOf: progress, encoding: .utf8) == String(total) else {
      throw Problem("Rendering stopped before the last frame.")
    }
    try? fm.removeItem(at: progress)
    if last < total {
      let image = thumbnail(in: dir, frame: total)
      await report(.frames(total, total, image))
    }
    await report(.phase(.encoding))
    let file = dir.appendingPathComponent("shot.mp4")
    var args = [
      "-nostdin", "-v", "error", "-framerate", "24", "-start_number", "1", "-i", "%03d.png",
    ]
    let sound = dir.appendingPathComponent("sound.wav")
    if fm.fileExists(atPath: sound.path) {
      args += ["-i", sound.path, "-c:a", "aac", "-b:a", "160k"]
    }
    args += [
      "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "16", "-movflags", "+faststart", file.path,
    ]
    try await execute(ffmpeg, args, folder: dir, timeout: 90)
    try Task.checkCancellation()
    let result = plan.result(on: cut, file: file)
    finished = true
    return result
  }
}
