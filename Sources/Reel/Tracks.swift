import AVFoundation
import SwiftUI

struct LayerTrack: Identifiable, Codable, Equatable {
  var id = UUID()
  var url: URL
  let video: Bool
  var at: Double
  var gain = 1.0
  var muted = false
  var hidden = false
  var artwork: Artwork?
  var linkedScene: Bool?
  // Absolute source seconds, visible timeline seconds and source playback rate.
  var sourceIn: Double?
  var span: Double?
  var playbackRate: Double?
  var detached: Bool?
}

struct MediaItem: Identifiable, Equatable {
  let url: URL
  let video: Bool
  let start: Double
  let length: Double
  var id: URL { url }
  var clip: Clip { Clip(url: url, start: start, length: length) }

  static func read(_ url: URL) async throws -> MediaItem {
    let source = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let video = try await source.loadTracks(withMediaType: .video).first
    var track = video
    if track == nil { track = try await source.loadTracks(withMediaType: .audio).first }
    guard let track else { throw Problem("Unsupported format.") }
    let range = try await track.load(.timeRange)
    guard range.duration.seconds.isFinite, range.duration.seconds > 0 else {
      throw Problem("Invalid duration.")
    }
    return MediaItem(
      url: url, video: video != nil, start: range.start.seconds, length: range.duration.seconds)
  }
}

extension Cut {
  var layers: [LayerTrack] {
    get { extraTracks ?? [] }
    set { extraTracks = newValue }
  }
  var files: [URL] { clips.map(\.url) + layers.map(\.url) + [music].compactMap { $0 } }
}
extension Project {
  var files: [URL] {
    var seen = Set<URL>()
    return ((library ?? []) + cuts.flatMap(\.files)).filter { seen.insert($0).inserted }
  }
}

extension Studio {
  func importMedia() {
    guard project != nil else {
      chooseFiles(new: true)
      return
    }
    guard canEdit else { return }
    let panel = NSOpenPanel()
    if !useAgent {
      panel.allowedContentTypes = [.movie, .audio, .folder]
    } else {
      panel.message =
        "Import media or add project files. Use dedicated folders only. Codex gets a working copy of their contents."
    }
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.prompt = "Import"
    if panel.runModal() == .OK { storeMedia(panel.urls) }
  }
  func storeMedia(_ urls: [URL]) {
    guard canEdit, project != nil else { return }
    run("Importing media") { [self] in
      let (items, failed) = try await Movie.scan(urls)
      try Task.checkCancellation()
      let existing = project?.files ?? []
      var seen = Set(existing)
      project?.library = items.map(\.url).filter { seen.insert($0).inserted } + existing
      libraryOpen = true
      save()
      try await collectProjectFiles(urls, media: items)
      if !useAgent && !failed.isEmpty {
        problem = "Couldn’t import\n" + failed.joined(separator: "\n")
      }
    }
  }
  func addToTrack(_ item: MediaItem, overlay: Bool, at t: Double? = nil) {
    guard canEdit else { return }
    var c = cut
    guard item.video || !c.clips.isEmpty else {
      problem = "Add a video to the main track first."
      return
    }
    let at = max(0, min(t ?? time, max(0, duration - 1 / rate)))
    if item.video && (!overlay || c.clips.isEmpty) {
      c.clips.append(item.clip)
    } else {
      c.layers.append(LayerTrack(url: item.url, video: item.video, at: at))
      tracksOpen = true
    }
    commit(
      c, title: item.video ? (overlay ? "Overlay video" : "Add video") : "Add audio",
      at: item.video && !overlay ? duration : at)
  }
  func commit(_ c: Cut, title: String, at: Double? = nil) {
    guard canEdit, c != cut else { return }
    let t = at ?? time
    pause()
    run("Updating tracks") { [self] in
      var next = c
      next.title = title
      let movie = try await Movie.assemble(next)
      try Task.checkCancellation()
      append(next)
      answer = ""
      setMovie(movie, cut: next, at: t)
    }
  }
  func moveBoundary(_ forward: Bool) {
    guard draft == nil else { return }
    pause()
    let positions = cut.clips.indices.map { cut.offset($0) } + cut.layers.map(\.at) + [duration]
    let t =
      forward
      ? positions.filter { $0 > time + 0.5 / rate }.min()
      : positions.filter { $0 < time - 0.5 / rate }.max()
    seek(min(max(0, duration - 1 / rate), t ?? (forward ? duration : 0)))
  }
  func zoomTimeline(_ factor: Double) { zoom = min(32, max(1, zoom * factor)) }
}

struct MediaLibrary: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    VStack(spacing: 8) {
      HStack {
        Text("Media").font(.headline)
        Spacer()
        Tool("xmark", "Close library") { s.libraryOpen = false }
      }
      Button {
        s.importMedia()
      } label: {
        Label("Import files", systemImage: "plus").frame(maxWidth: .infinity)
      }.controlSize(.large).disabled(!s.canEdit)
      ScrollView {
        LazyVStack(spacing: 6) {
          ForEach(s.project?.files ?? [], id: \.self) { url in
            MediaRow(url: url)
          }
        }
      }
      Text("Drop here to import").font(.caption).foregroundStyle(.secondary)
    }.padding(10).frame(width: 235).background(surface, in: .rect(cornerRadius: 10))
      .dropDestination(for: URL.self) { urls, _ in
        s.storeMedia(urls)
        return true
      }
  }
}

struct MediaRow: View {
  @EnvironmentObject var s: Studio
  let url: URL
  @State var item: MediaItem?
  @State var image: CGImage?
  @State var missing = false
  var body: some View {
    HStack(spacing: 7) {
      Group {
        if let image {
          Image(decorative: image, scale: 1).resizable().scaledToFill()
        } else {
          Image(systemName: missing ? "exclamationmark.triangle" : "waveform").foregroundStyle(
            .secondary)
        }
      }.frame(width: 54, height: 38).background(bg).clipShape(.rect(cornerRadius: 5))
        .draggable(url)
      VStack(alignment: .leading, spacing: 4) {
        Text(url.lastPathComponent).help(url.lastPathComponent).font(
          .system(size: 12, weight: .medium)
        ).lineLimit(1)
          .truncationMode(.middle)
        Text(item.map { clock($0.length) } ?? (missing ? "Unavailable" : "…")).font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      if let item {
        if item.video {
          Button {
            s.addToTrack(item, overlay: true)
          } label: {
            Image(systemName: "square.on.square")
          }.help("Overlay on a new track at the playhead")
        }
        Button {
          s.addToTrack(item, overlay: false)
        } label: {
          Image(systemName: "plus.circle")
        }
        .help(item.video ? "Append to timeline" : "Add audio at the playhead")
      }
    }.buttonStyle(.plain).padding(5).background(.white.opacity(0.04), in: .rect(cornerRadius: 7))
      .disabled(!s.canEdit)
      .task(id: url) {
        do {
          let media = try await MediaItem.read(url)
          item = media
          if media.video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 150, height: 150)
            image = try? await generator.image(at: seconds(media.start + media.length * 0.25)).image
          }
        } catch { missing = true }
      }
  }
}
