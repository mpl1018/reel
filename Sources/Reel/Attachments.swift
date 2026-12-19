import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct Reference: Identifiable {
  struct Sample {
    let time: Double?
    let jpeg: Data
  }
  let id = UUID()
  let name: String
  let duration: Double?
  let samples: [Sample]
  let thumbnail: CGImage
  var original: URL?

  var label: String {
    if duration == nil { return "Photo" }
    return "\(samples.count) frames · no audio"
  }
  static func jpeg(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
    else {
      throw Problem("Couldn’t prepare the photo.")
    }
    CGImageDestinationAddImage(
      dest, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
      throw Problem("Couldn’t prepare the attachment.")
    }
    return data as Data
  }
  static let allowedTypes: [UTType] = [.jpeg, .png, .heic, .heif, .tiff, .gif, .webP, .bmp, .movie]
  static func read(_ url: URL) async throws -> Reference {
    guard url.isFileURL else { throw Problem("Select a file on your Mac.") }
    guard let type = UTType(filenameExtension: url.pathExtension),
      allowedTypes.contains(where: { type.conforms(to: $0) })
    else {
      throw Problem("Choose a photo or video to attach to the chat.")
    }
    if type.conforms(to: .image) {
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let identifier = CGImageSourceGetType(source), let format = UTType(identifier as String),
        allowedTypes.contains(where: { format.conforms(to: $0) }),
        let image = CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1280,
          ] as CFDictionary)
      else { throw Problem("Couldn’t read this photo. Try a JPEG or PNG.") }
      return Reference(
        name: url.lastPathComponent, duration: nil,
        samples: [Sample(time: nil, jpeg: try jpeg(image))], thumbnail: image, original: url)
    }
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw Problem("Chat supports photos and videos. Add audio from Media.")
    }
    let range = try await track.load(.timeRange)
    let d = range.duration.seconds
    guard d.isFinite, d > 0 else { throw Problem("Invalid video duration.") }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 896, height: 896)
    generator.requestedTimeToleranceBefore = seconds(0.1)
    generator.requestedTimeToleranceAfter = seconds(0.1)
    let count = Int(min(6, max(1, ceil(d * 2))))
    var samples = [Sample]()
    var thumb: CGImage?
    for i in 0..<count {
      try Task.checkCancellation()
      let frame = try await generator.image(
        at: range.start + seconds(d * (Double(i) + 0.5) / Double(count)))
      let t = (frame.actualTime - range.start).seconds
      if samples.last?.time == t { continue }
      if thumb == nil { thumb = frame.image }
      samples.append(Sample(time: t, jpeg: try jpeg(frame.image)))
    }
    guard let thumb else { throw Problem("Couldn’t read this video.") }
    return Reference(
      name: url.lastPathComponent, duration: d, samples: samples, thumbnail: thumb, original: url)
  }
}

extension Studio {
  func chooseReferences() {
    guard canEdit else { return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = Reference.allowedTypes
    panel.allowsMultipleSelection = true
    panel.prompt = "Attach"
    if panel.runModal() == .OK { attach(panel.urls) }
  }
  func attach(_ urls: [URL]) {
    guard canEdit, !urls.isEmpty else { return }
    if useAgent
      && urls.contains(where: { file in
        guard let type = UTType(filenameExtension: file.pathExtension) else { return true }
        return !Reference.allowedTypes.contains { type.conforms(to: $0) }
      })
    {
      guard let project, let url else { return }
      run("Adding project files") { [self] in
        let workspace = try await prepareProject(project, file: url)
        try await workspace.addFiles(urls)
        answer = "Added to Project files · " + urls.map(\.lastPathComponent).joined(separator: ", ")
      }
      return
    }
    guard urls.count + references.count <= 6 else {
      problem = "Attach up to six files per message."
      return
    }
    run("Preparing attachments") { [self] in
      var items = references
      for url in urls {
        try Task.checkCancellation()
        items.append(try await Reference.read(url))
      }
      try Task.checkCancellation()
      references = items
      focusInput.toggle()
    }
  }
}
