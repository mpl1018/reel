import AVFoundation
import CoreText
import Foundation

// Generated source is an editable record. Opening, seeking and exporting a
// project only read the rendered alpha movie, never evaluate saved code.
struct Artwork: Codable, Equatable {
  var title: String
  var start: Double
  var end: Double
  var code: String
  var notes: [Int]?
  var replace: Int?
  var review: String?
  var approved: Bool?
  var model: String?
  var sampled: [Double]?
  var renderer: String?
}

enum Drawing {
  static let directory = URL.applicationSupportDirectory.appendingPathComponent(
    "Reel/Drawings", isDirectory: true)

  struct Mark: Codable {
    let kind: String
    let points: [Double]
    let color: String
    let width: Double
    let alpha: Double
    let label: String?
    func paint(_ ctx: CGContext, limit: Double) throws {
      let p = points
      guard p.count <= 2000, p.allSatisfy({ abs($0) <= limit * 8 }),
        (0...limit).contains(width), alpha.isFinite,
        color.count == 7, color.first == "#", let rgb = UInt32(color.dropFirst(), radix: 16)
      else { throw Problem("Use #RRGGBB colors, finite coordinates and positive widths.") }
      let ink = CGColor(
        red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
        blue: Double(rgb & 255) / 255, alpha: max(0, min(1, alpha)))
      ctx.setFillColor(ink)
      ctx.setStrokeColor(ink)
      ctx.setLineWidth(width)
      switch kind {
      case "ellipse" where p.count == 4 && p[2] >= 0 && p[3] >= 0:
        ctx.addEllipse(
          in: CGRect(x: p[0] - p[2], y: p[1] - p[3], width: p[2] * 2, height: p[3] * 2))
      case "path" where p.count >= 4 && p.count % 2 == 0:
        ctx.move(to: CGPoint(x: p[0], y: p[1]))
        for i in stride(from: 2, to: p.count, by: 2) {
          ctx.addLine(to: CGPoint(x: p[i], y: p[i + 1]))
        }
      case "text" where p.count == 3 && (1...limit).contains(p[2]):
        guard let label, label.utf8.count <= 240 else { throw Problem("Text is too long.") }
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, p[2], nil)
        let line = CTLineCreateWithAttributedString(
          NSAttributedString(
            string: label,
            attributes: [
              NSAttributedString.Key(kCTFontAttributeName as String): font,
              NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
            ]))
        ctx.saveGState()
        ctx.translateBy(x: p[0], y: p[1])
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        return
      default: throw Problem("Invalid geometry in \(kind.prefix(20)).")
      }
      ctx.drawPath(using: width == 0 ? .fill : .stroke)
    }
  }

  static func compute(_ art: Artwork, size: CGSize, fps: Double, count: Int) async throws
    -> [[Mark]]
  {
    guard art.code.utf8.count <= 32000, !art.code.isEmpty, (1...450).contains(count)
    else { throw Problem("The program exceeds the preview limit.") }
    let script = """
      (function(){
        "use strict";
        const W=\(Int(size.width)),H=\(Int(size.height)),D=\(art.end-art.start);
        const frames=[];
        for(let f=0;f<\(count);f++){
          let marks=[];
          function emit(kind,points,color,width,alpha,label){
            if(marks.length>=700) throw Error("Too many shapes per frame");
            marks.push({kind,points,color,width,alpha,label});
          }
          const solid=(kind,x,y,z,sx,sy,sz,rx,ry,rz,c)=>emit("solid",[x,y,z,sx,sy,sz,rx,ry,rz],c,0,1,kind);
          const path=(p,c,w=0,a=1)=>emit("path",p,c,w,a);
          const ellipse=(x,y,rx,ry,c,w=0,a=1)=>emit("ellipse",[x,y,rx,ry],c,w,a);
          const text=(s,x,y,px,c,a=1)=>emit("text",[x,y,px],c,0,a,s);
          (function(t,u,T){
            \(art.code)
          })(f/\(fps),f/Math.max(1,\(count)-1),\(art.start)+f/\(fps));
          frames.push(marks);
        }
        return JSON.stringify(frames);
      })()
      """
    let fm = FileManager.default
    let bin = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(
      "ReelDraw")
    #if DEBUG
      let local = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
          ".build/debug/ReelDraw")
      let worker = [bin, local].compactMap { $0 }.first { fm.isExecutableFile(atPath: $0.path) }
    #else
      let worker = bin
    #endif
    guard let worker, fm.isExecutableFile(atPath: worker.path) else {
      throw Problem("Drawing engine missing. Rebuild Reel.")
    }
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: dir) }
    let input = dir.appendingPathComponent("in")
    let output = dir.appendingPathComponent("out")
    try Data(script.utf8).write(to: input)
    try Data().write(to: output)
    let proc = Process()
    proc.executableURL = worker
    proc.currentDirectoryURL = dir
    proc.environment = ["JSC_useJIT": "false"]
    proc.standardInput = try FileHandle(forReadingFrom: input)
    proc.standardOutput = try FileHandle(forWritingTo: output)
    proc.standardError = FileHandle.nullDevice
    try Task.checkCancellation()
    try proc.run()
    defer { if proc.isRunning { proc.terminate() } }
    while proc.isRunning { try await Task.sleep(for: .milliseconds(25)) }
    try Task.checkCancellation()
    let data = try Data(contentsOf: output)
    guard proc.terminationStatus == 0 else {
      let info =
        proc.terminationStatus == 1
        ? String(decoding: data.prefix(220), as: UTF8.self)
        : "computation limit (\(proc.terminationStatus))"
      throw Problem("Animation error: " + info)
    }
    guard data.count <= 20_000_000,
      let list = try? JSONDecoder().decode([[Mark]].self, from: data),
      list.count == count, list.allSatisfy({ $0.count <= 700 }),
      list.contains(where: { $0.contains(where: { $0.alpha > 0 }) })
    else {
      throw Problem("The drawing is empty, too complex or contains invalid values.")
    }
    return list
  }

  static func deleteTemp(_ file: URL) {
    try? FileManager.default.removeItem(at: file)
    try? FileManager.default.removeItem(
      at: file.deletingPathExtension().appendingPathExtension("blend"))
  }

  @discardableResult
  static func render(
    _ art: Artwork, movie: Movie, to url: URL, draft: Bool = false,
    cached: [[Mark]]? = nil, report: @escaping Report
  )
    async throws -> [[Mark]]
  {
    let canvas = movie.video.renderSize
    // Keep the program's coordinate system fixed, even for absolute pixel positions.
    let fullSize = ExportOptions.fit(movie.sourceSize, limit: 3840)
    let size =
      draft
      ? CGSize(
        width: max(2, floor(canvas.width / 4) * 2),
        height: max(2, floor(canvas.height / 4) * 2)) : fullSize
    let fps = min(30, max(1, movie.fps))
    let count = Int(ceil((art.end - art.start) * fps - 0.000001))
    await report(.phase(.computing))
    let list: [[Mark]]
    if let cached {
      guard cached.count == count else { throw Problem("Preview timing changed.") }
      list = cached
    } else {
      list = try await compute(art, size: canvas, fps: fps, count: count)
    }
    try Task.checkCancellation()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let use3D = art.renderer == "blender"
    defer { if use3D { try? FileManager.default.removeItem(at: folder) } }
    if use3D {
      try await BlenderLayer.render(
        list, size: canvas, output: size, fps: fps, dir: folder, report: report)
    } else {
      await report(.phase(.drawing))
    }
    await report(.frames(0, count, nil))
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let w = Int(size.width)
    let h = Int(size.height)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: w, AVVideoHeightKey: h,
      ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
      ])
    guard writer.canAdd(input) else { throw Problem("Couldn’t create the transparent layer.") }
    writer.add(input)
    guard writer.startWriting() else {
      throw writer.error ?? Problem("Couldn’t start rendering.")
    }
    writer.startSession(atSourceTime: .zero)
    defer { if writer.status == .writing { writer.cancelWriting() } }
    guard let pool = adaptor.pixelBufferPool else {
      throw Problem("Couldn’t prepare the image.")
    }
    for (i, marks) in list.enumerated() {
      try Task.checkCancellation()
      let deadline = ContinuousClock.now.advanced(by: .seconds(12))
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing, ContinuousClock.now < deadline else {
          throw writer.error ?? Problem("Layer creation was interrupted.")
        }
        try await Task.sleep(for: .milliseconds(5))
      }
      try autoreleasepool {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
          let b = buffer,
          CVPixelBufferLockBaseAddress(b, []) == kCVReturnSuccess
        else { throw Problem("Not enough memory for this animation.") }
        do {
          defer { CVPixelBufferUnlockBaseAddress(b, []) }
          guard
            let ctx = CGContext(
              data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8,
              bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.premultipliedFirst.rawValue)
          else { throw Problem("Couldn’t draw the layer.") }
          ctx.clear(CGRect(origin: .zero, size: size))
          if use3D {
            let frame = folder.appendingPathComponent(String(format: "%03d.png", i + 1))
            guard let src = CGImageSourceCreateWithURL(frame as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil), image.width == w,
              image.height == h
            else {
              throw Problem("Blender couldn’t render frame \(i+1).")
            }
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
          } else {
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: size.width / canvas.width, y: -size.height / canvas.height)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for m in marks { try m.paint(ctx, limit: max(canvas.width, canvas.height)) }
          }
        }
        guard adaptor.append(b, withPresentationTime: seconds(Double(i) / fps)) else {
          throw writer.error ?? Problem("Layer encoding failed.")
        }
      }
      if i % 5 == 0 || i + 1 == count { await report(.frames(i + 1, count, nil)) }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: seconds(art.end - art.start))
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? Problem("Incomplete layer.") }
    if use3D {
      try FileManager.default.moveItem(
        at: folder.appendingPathComponent("scene.blend"),
        to: url.deletingPathExtension().appendingPathExtension("blend"))
    }
    return list
  }
}
