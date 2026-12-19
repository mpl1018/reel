import CoreGraphics
import Foundation

enum BlenderLayer {
  static let binary = "/Applications/Blender.app/Contents/MacOS/Blender"
  static var driver: URL? {
    if let url = Bundle.main.url(forResource: "reel_overlay", withExtension: "py") { return url }
    #if DEBUG
      return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("scripts/reel_overlay.py")
    #else
      return nil
    #endif
  }
  static var installed: Bool {
    FileManager.default.isExecutableFile(atPath: binary) && driver != nil
  }
  static var instructions: String {
    guard installed else {
      return "Blender is unavailable. Use only 2D functions and explain if Blender was requested."
    }
    return """
      For an actual 3D model or a Blender request use a new transparent Blender scene by setting "renderer":"blender" INSIDE artwork. Write JavaScript as usual but call ONLY solid(shape,x,y,z,rx,ry,rz,rotX,rotY,rotZ,'#RRGGBB') in this mode. Shape is 'sphere', 'box', 'cone', 'cylinder', 'ico' or 'torus'. Positions and positive half sizes in pixels. X right, Y down, positive Z toward camera. Orthographic camera, Euler rotations in radians around Blender axes (X right, Y up, Z forward). Cone tip along +Z. Torus lies in XY, tube radius 15 percent. Animate via t or u, maintaining identical count, primitive type and color in identical order at every frame. Up to 64 parts. Use thoughtful motion and detail. No Python. Do not mix 2D calls with solids. For flat graphics omit renderer and use 2D calls.
      """
  }
  struct Job: Encodable {
    let width: Int, height: Int, renderWidth: Int, renderHeight: Int
    let fps: Double
    let frames: [[Drawing.Mark]]
  }
  static func validate(_ frames: [[Drawing.Mark]], size: CGSize) throws {
    let shapes: Set<String> = ["sphere", "box", "cone", "cylinder", "ico", "torus"]
    let limit = max(size.width, size.height)
    guard let first = frames.first, (1...64).contains(first.count), frames.count <= 450 else {
      throw Problem("Each Blender frame needs 1 to 64 solids.")
    }
    for frame in frames {
      guard frame.count == first.count else {
        throw Problem("The number of solids must stay the same.")
      }
      for (m, base) in zip(frame, first) {
        guard m.kind == "solid", let kind = m.label, shapes.contains(kind), m.label == base.label,
          m.color == base.color, m.color.utf8.count == 7, m.color.hasPrefix("#"),
          m.color.dropFirst().allSatisfy(\.isHexDigit),
          m.points.count == 9, m.points.prefix(3).allSatisfy({ abs($0) <= limit * 6 }),
          m.points[3...5].allSatisfy({ (0.00001...limit * 3).contains($0) }),
          m.points.suffix(3).allSatisfy({ abs($0) < 10000 })
        else {
          throw Problem(
            "Use solid with a fixed shape and color, nine numbers and positive dimensions.")
        }
      }
    }
  }
  static func render(
    _ list: [[Drawing.Mark]], size: CGSize, output: CGSize, fps: Double, dir: URL,
    report: @escaping Report
  ) async throws {
    guard installed, let driver else {
      throw Problem("Install Blender in Applications to create 3D layers.")
    }
    try validate(list, size: size)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let job = Job(
      width: Int(size.width), height: Int(size.height),
      renderWidth: Int(output.width), renderHeight: Int(output.height), fps: fps, frames: list)
    try JSONEncoder().encode(job).write(to: dir.appendingPathComponent("geometry.json"))
    await report(.phase(.rendering))
    await report(.frames(0, list.count, nil))
    var last = 0
    let progress = dir.appendingPathComponent("progress")
    try await SceneRender.execute(
      binary,
      [
        "--background", "--factory-startup", "--disable-autoexec", "-t", "4", "--python-exit-code",
        "1", "-P", driver.path, "--", dir.path,
      ], folder: dir, timeout: 360
    ) {
      if let data = try? String(contentsOf: progress, encoding: .utf8), let n = Int(data), n > last,
        n <= list.count
      {
        last = n
        await report(.frames(n, list.count, SceneRender.thumbnail(in: dir, frame: n)))
      }
    }
    guard try String(contentsOf: progress, encoding: .utf8) == String(list.count) else {
      throw Problem("Blender didn’t finish rendering.")
    }
    await report(.phase(.encoding))
  }
}
