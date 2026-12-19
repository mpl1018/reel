import AVFoundation
import SwiftUI

private enum Lane: Hashable {
  case main, voice, music
  case extra(UUID)
  var height: CGFloat { self == .main ? 47 : 30 }
}

struct Timeline: View {
  @EnvironmentObject var s: Studio
  @State private var scroll = ScrollPosition(edge: .leading)
  @State private var offset: CGFloat = 0
  @State private var rangeTool = false
  @State private var selectingRange = false
  @State private var selectionRange: Note?
  @State private var dropping = false

  private var rows: [Lane] {
    guard s.tracksOpen, !s.cut.clips.isEmpty else { return [.main] }
    let layers = s.cut.layers
    var list = layers.filter(\.video).reversed().map { Lane.extra($0.id) }
    list.append(.main)
    if s.cut.clips.contains(where: { s.movie?.audioRegions[$0.id] != nil }) { list.append(.voice) }
    if s.cut.music != nil { list.append(.music) }
    list += layers.filter { !$0.video }.map { .extra($0.id) }
    return list
  }

  var body: some View {
    let list = rows
    let h = list.reduce(CGFloat(22)) { $0 + $1.height + 3 }
    GeometryReader { geo in
      let viewport = max(1, geo.size.width - 85)
      let width = viewport * s.zoom
      let duration = max(s.duration, 0.001)
      let x = width * s.time / duration
      ScrollView(.vertical, showsIndicators: h > 188) {
        HStack(alignment: .top, spacing: 7) {
          VStack(spacing: 3) {
            Button {
              rangeTool.toggle()
            } label: {
              Label("Range", systemImage: "selection.pin.in.out")
                .font(.system(size: 11, weight: .medium)).frame(width: 74, height: 19)
                .foregroundStyle(rangeTool ? accent : Color.secondary)
                .background(
                  rangeTool ? accent.opacity(0.13) : Color.clear,
                  in: .rect(cornerRadius: 4))
            }.buttonStyle(.plain)
              .disabled(!s.canEdit || s.duration == 0)
              .help("Drag across any track to write a range note. You can also Shift-drag.")
              .accessibilityValue(rangeTool ? "On" : "Off")
            ForEach(list, id: \.self) { lane in
              header(lane).frame(width: 76, height: lane.height)
            }
          }
          ScrollView(.horizontal, showsIndicators: false) {
            VStack(spacing: 3) {
              ruler(width, duration).frame(height: 19)
                .help("Drag here to note a range, or Shift-drag on any track")
              ForEach(list, id: \.self) { lane in
                content(lane, width, duration)
                  .frame(width: width, height: lane.height, alignment: .leading)
                  .background(.white.opacity(0.035), in: .rect(cornerRadius: 5))
                  .overlay(alignment: .leading) { regions(lane, width, duration) }
                  .clipped()
                  .contentShape(Rectangle())
              }
            }.frame(width: width, alignment: .leading)
              .overlay {
                if dropping {
                  Text("Drop to create a new track").font(.callout).padding(8)
                    .background(.regularMaterial, in: .capsule)
                    .offset(x: offset + (viewport - width) / 2)
                    .allowsHitTesting(false)
                }
              }
              .contentShape(Rectangle())
              .dropDestination(for: URL.self) { urls, point in
                guard s.canEdit else { return false }
                s.add(urls, layerAt: point.x / width * duration)
                return true
              } isTargeted: {
                dropping = $0
              }
              .gesture(
                DragGesture(minimumDistance: 0).onChanged { v in
                  if !s.dragging {
                    s.pause()
                    selectingRange =
                      s.canEdit && s.duration > 0
                      && (rangeTool || v.startLocation.y < 22
                        || NSEvent.modifierFlags.contains(.shift))
                    var top = 22.0
                    s.selection = nil
                    let clicked = v.startLocation.x / width * duration
                    for lane in list {
                      if v.startLocation.y >= top && v.startLocation.y < top + lane.height {
                        s.selection =
                          segments(lane).first(where: {
                            clicked >= $0.start && clicked < $0.start + $0.length
                          })?.target
                        break
                      }
                      top += lane.height + 3
                    }
                    NSApp.keyWindow?.makeFirstResponder(nil)
                  }
                  if selectingRange && abs(v.translation.width) > 3 {
                    selectionRange = Note.range(
                      v.startLocation.x / width * duration,
                      v.location.x / width * duration, duration: duration, fps: s.rate)
                  } else {
                    selectionRange = nil
                  }
                  s.dragging = true
                  s.seek(min(duration - 1 / s.rate, max(0, v.location.x / width * duration)))
                }.onEnded { _ in
                  s.dragging = false
                  if let range = selectionRange {
                    s.selection = nil
                    rangeTool = false
                    s.annotate(edit: range)
                  }
                  selectingRange = false
                  selectionRange = nil
                }
              )
              .overlay(alignment: .topLeading) {
                if let range = selectionRange ?? s.draft, let end = range.end {
                  Rectangle().fill(accent.opacity(0.19))
                    .overlay(Rectangle().strokeBorder(accent, lineWidth: 1.5))
                    .frame(width: max(2, width * (end - range.at) / duration), height: h - 3)
                    .offset(x: width * range.at / duration).allowsHitTesting(false)
                }
                ZStack(alignment: .top) {
                  Rectangle().fill(.white).frame(width: 1.5, height: h - 3)
                  RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 9, height: 8)
                }.shadow(radius: 2).offset(x: min(width - 9, max(0, x - 4.5))).allowsHitTesting(
                  false)
              }
          }.frame(width: viewport, height: h, alignment: .top)
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: CGFloat.self) {
              $0.contentOffset.x
            } action: { _, v in
              offset = v
            }
            .onChange(of: width) { old, _ in
              let anchor = min(viewport, max(0, old * s.time / duration - offset))
              scroll.scrollTo(x: max(0, min(width - viewport, x - anchor)))
            }
            .onChange(of: s.time) { _, _ in
              if !s.dragging && (x < offset || x > offset + viewport) {
                scroll.scrollTo(x: max(0, min(width - viewport, x - viewport * 0.25)))
              }
            }
        }
      }.scrollBounceBehavior(.basedOnSize, axes: .vertical)
    }.frame(height: min(h, 188)).disabled(s.draft != nil)
  }

  private func ruler(_ width: CGFloat, _ duration: Double) -> some View {
    ZStack(alignment: .topLeading) {
      Canvas { context, size in
        let tick: Double =
          [
            0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600, 7200, 14400,
            86400,
          ].first { $0 * Double(width) / duration > 72 } ?? 86400
        var path = Path()
        for i in 0...Int(duration / tick * 4) {
          let t = Double(i) * tick / 4
          let x = t / duration * width
          path.move(to: .init(x: x, y: 14))
          path.addLine(to: .init(x: x, y: i % 4 == 0 ? 5 : 11))
          if i % 4 == 0 && x < width - 43 {
            let text = tick >= 1 ? String(clock(t).dropLast(3)) : clock(t)
            context.draw(
              Text(text).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary),
              at: .init(x: x + 5, y: 9), anchor: .leading)
          }
        }
        context.stroke(path, with: .color(.white.opacity(0.25)), lineWidth: 1)
      }
      ForEach(s.cut.notes) { note in
        noteMarker(note, scale: width / duration)
      }
    }
  }

  private func noteMarker(_ note: Note, scale: CGFloat) -> some View {
    let length: CGFloat = note.end.map { CGFloat($0 - note.at) * scale } ?? 7
    let x = CGFloat(note.at) * scale - (note.end == nil ? 3.0 : 0.0)
    return Capsule().fill(s.excludedNotes.contains(note.id) ? Color.gray : accent)
      .frame(width: max(3, length), height: note.end == nil ? 7 : 5)
      .offset(x: x, y: 12)
      .help(note.timeLabel + "  " + note.text)
  }

  private struct Segment {
    let target: TimelineTarget
    let start: Double
    let length: Double
  }
  private func segments(_ lane: Lane) -> [Segment] {
    switch lane {
    case .main:
      var t = 0.0
      return s.cut.clips.map { clip in
        defer { t += clip.duration }
        return Segment(target: .video(clip.id), start: t, length: clip.duration)
      }
    case .voice:
      return s.cut.clips.compactMap { clip in
        guard let a = s.movie?.audioRegions[clip.id], let span = a.span else { return nil }
        return Segment(target: .voice(clip.id), start: a.at, length: span)
      }
    case .music: return [Segment(target: .music, start: 0, length: s.movie?.musicLength ?? 0)]
    case .extra(let id):
      guard let l = s.cut.layers.first(where: { $0.id == id }), let len = s.movie?.lengths[id]
      else { return [] }
      return [Segment(target: .layer(id), start: l.at, length: len)]
    }
  }
  private func regions(_ lane: Lane, _ width: Double, _ d: Double) -> some View {
    let parts = segments(lane)
    return ZStack(alignment: .leading) {
      ForEach(parts.indices, id: \.self) { i in
        let r = parts[i]
        RoundedRectangle(cornerRadius: 4)
          .strokeBorder(
            s.selection == r.target ? accent : .white.opacity(0.16),
            lineWidth: s.selection == r.target ? 2 : 1
          )
          .frame(width: max(1, width * r.length / d), height: lane.height)
          .overlay { ClipMenu(studio: s, target: r.target, start: r.start, length: r.length) }
          .offset(x: width * r.start / d)
      }
    }
  }
  @ViewBuilder private func content(_ lane: Lane, _ width: CGFloat, _ d: Double) -> some View {
    switch lane {
    case .main:
      ZStack(alignment: .leading) {
        if !s.cut.clips.isEmpty { Filmstrip(width: width).environmentObject(s) }
        ForEach(s.cut.clips.indices, id: \.self) { i in
          let clip = s.cut.clips[i]
          Text(clip.name).font(.system(size: 10, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 6).frame(
              width: max(1, width * clip.duration / d), alignment: .leading
            )
            .background(.black.opacity(0.55)).clipped()
            .frame(height: 47, alignment: .bottom)
            .overlay(alignment: .leading) { Rectangle().fill(bg).frame(width: 2) }
            .offset(x: width * s.cut.offset(i) / d)
        }
      }.clipShape(.rect(cornerRadius: 5))
    case .voice:
      wave(s.movie?.voiceTrack, width: width)
    case .music:
      wave(s.movie?.musicTrack, width: width)
        .frame(width: width * min(1, (s.movie?.musicLength ?? 0) / d), alignment: .leading)
        .clipped()
        .overlay(alignment: .leading) { title(s.cut.music?.lastPathComponent ?? "") }
    case .extra(let id):
      if let row = s.cut.layers.first(where: { $0.id == id }) {
        let w = width * min(1, (s.movie?.lengths[id] ?? 0) / d)
        ZStack(alignment: .leading) {
          if row.video {
            Color.indigo.opacity(row.hidden ? 0.18 : 0.6)
          } else {
            wave(s.movie?.soundTracks[id], width: width).offset(x: -width * row.at / d)
          }
          title(row.artwork?.title ?? row.url.lastPathComponent)
        }.frame(width: w, alignment: .leading).clipped().clipShape(.rect(cornerRadius: 5))
          .offset(x: width * row.at / d)
      }
    }
  }
  private func title(_ text: String) -> some View {
    Text(text).font(.caption).lineLimit(1).padding(.horizontal, 5).background(
      .black.opacity(0.45), in: .rect(cornerRadius: 4)
    ).padding(.leading, 4)
  }
  private func wave(_ track: AVAssetTrack?, width: CGFloat) -> some View {
    Waveform(movie: s.movie, track: track, duration: s.duration).frame(width: width).background(
      Color.teal.opacity(0.22))
  }

  @ViewBuilder private func header(_ lane: Lane) -> some View {
    let c = s.cut
    HStack(spacing: 6) {
      switch lane {
      case .main:
        Button("V1") {
          s.selection = nil
          s.pause()
          s.seek(s.cut.offset(s.cut.index(s.time)))
        }.help("Main video")
        Spacer()
        Button {
          s.libraryOpen.toggle()
        } label: {
          Image(systemName: "plus")
        }.help("Add media")
      case .voice:
        Text("A1")
        Spacer()
        let muted = c.clips.filter { s.movie?.audioRegions[$0.id] != nil }.allSatisfy(\.muted)
        Button {
          var next = c
          for i in next.clips.indices where s.movie?.audioRegions[next.clips[i].id] != nil {
            next.clips[i].muted = !muted
          }
          s.commit(next, title: muted ? "Unmute original audio" : "Mute original audio")
        } label: {
          Image(systemName: muted ? "speaker.slash" : "speaker.wave.2")
        }.disabled(!s.canEdit).help("Original audio")
      case .music:
        Image(systemName: "music.note")
        Spacer()
        Menu {
          ForEach([0, 25, 50, 75, 100], id: \.self) { n in
            Button("\(n) %") {
              var next = c
              next.gain = Double(n) / 100
              s.commit(next, title: "Music volume")
            }
          }
          Button("Remove music") {
            var next = c
            next.music = nil
            s.commit(next, title: "Remove music")
          }
        } label: {
          Text("\(Int(c.gain*100))%")
        }.menuStyle(.borderlessButton).disabled(!s.canEdit)
      case .extra(let id):
        if let i = c.layers.firstIndex(where: { $0.id == id }) {
          let row = c.layers[i]
          let number = c.layers[...i].filter { $0.video == row.video }.count
          Button((row.video ? "V" : "A") + String(number + 1)) {
            s.selection = .layer(id)
            s.pause()
            s.seek(row.at)
          }.help(row.url.lastPathComponent)
          Spacer()
          if row.video {
            Button {
              var next = c
              next.layers[i].hidden.toggle()
              s.commit(next, title: "Track visibility")
            } label: {
              Image(systemName: row.hidden ? "eye.slash" : "eye")
            }.disabled(!s.canEdit).help("Show or hide video")
          }
          Menu {
            if row.artwork?.renderer == "blender" || row.linkedScene == true {
              Button("Show Blender File") {
                NSWorkspace.shared.activateFileViewerSelecting([
                  row.url.deletingPathExtension().appendingPathExtension("blend")
                ])
              }
            }
            Button("Move to Playhead") {
              var next = c
              next.layers[i].at = s.time
              s.commit(next, title: "Move track")
            }
            if !row.video || s.movie?.audioRegions[id] != nil {
              Button(row.muted ? "Unmute" : "Mute") {
                var next = c
                next.layers[i].muted.toggle()
                s.commit(next, title: "Track audio")
              }
              Menu("Volume") {
                ForEach([25, 50, 75, 100], id: \.self) { n in
                  Button("\(n) %") {
                    var next = c
                    next.layers[i].gain = Double(n) / 100
                    next.layers[i].muted = false
                    s.commit(next, title: "Track volume")
                  }
                }
              }
            }
            Button("Remove Track") {
              var next = c
              next.layers.remove(at: i)
              s.commit(next, title: "Remove Track")
            }
          } label: {
            Image(systemName: row.muted && row.detached != true ? "speaker.slash" : "ellipsis")
          }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(!s.canEdit)
        }
      }
    }.buttonStyle(.plain).padding(.horizontal, 6).font(.system(size: 11, weight: .medium))
      .foregroundStyle(.secondary)
  }
}

private struct Filmstrip: View {
  @EnvironmentObject var s: Studio
  let width: CGFloat
  var body: some View {
    let count = max(18, Int(width / 66))
    LazyHStack(spacing: 0) {
      ForEach(0..<count, id: \.self) { i in
        let index = min(17, i * 18 / count)
        FrameCell(
          movie: s.movie, time: (Double(i) + 0.5) * s.duration / Double(count),
          fallback: s.thumbs.indices.contains(index) ? s.thumbs[index] : nil, detailed: count > 18
        )
        .frame(width: width / Double(count), height: 47).clipped()
      }
    }.frame(width: width, height: 47)
  }
}

private struct FrameCell: View {
  let movie: Movie?
  let time: Double
  let fallback: CGImage?
  let detailed: Bool
  @State var image: CGImage?
  var body: some View {
    Group {
      if let frame = image ?? fallback {
        Image(decorative: frame, scale: 1).resizable().scaledToFill()
      } else {
        surface
      }
    }.task(id: "\(movie.map {ObjectIdentifier($0.asset).hashValue} ?? 0)-\(time)") {
      image = nil
      if detailed, let movie {
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let frame = try? await movie.image(at: time, width: 170)
        if !Task.isCancelled { image = frame }
      }
    }
  }
}
private struct Waveform: View {
  let movie: Movie?
  let track: AVAssetTrack?
  let duration: Double
  @State var peaks = [Float]()
  var body: some View {
    Canvas { context, size in
      guard !peaks.isEmpty else { return }
      var path = Path()
      for x in stride(from: 0.0, to: size.width, by: 2.5) {
        let start = Int(x / size.width * Double(peaks.count))
        let end = min(
          peaks.count, max(start + 1, Int((x + 2.5) / size.width * Double(peaks.count))))
        let height = max(
          0.7, Double(peaks[start..<end].max() ?? 0).squareRoot() * size.height * 0.49)
        path.move(to: .init(x: x, y: size.height / 2 - height))
        path.addLine(to: .init(x: x, y: size.height / 2 + height))
      }
      context.stroke(path, with: .color(.mint.opacity(0.77)), lineWidth: 1.55)
    }.task(id: track.map(ObjectIdentifier.init)) {
      peaks = []
      if let movie, let track, duration > 0 {
        let values = await Self.read(movie, track, duration)
        if !Task.isCancelled { peaks = values }
      }
    }
  }

  nonisolated static func read(_ movie: Movie, _ track: AVAssetTrack, _ duration: Double) async
    -> [Float]
  {
    guard let reader = try? AVAssetReader(asset: movie.asset) else { return [] }
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: false,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsNonInterleaved: false,
      ])
    guard reader.canAdd(output) else { return [] }
    reader.add(output)
    guard reader.startReading() else { return [] }
    defer { reader.cancelReading() }
    let count = 8192
    var samples = [Float](repeating: 0, count: count)
    while !Task.isCancelled, let buffer = output.copyNextSampleBuffer() {
      guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
      let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
      let length = CMSampleBufferGetDuration(buffer).seconds
      guard start.isFinite, length.isFinite else { continue }
      var data: UnsafeMutablePointer<Int8>?
      var n = 0
      guard
        CMBlockBufferGetDataPointer(
          block, atOffset: 0, lengthAtOffsetOut: &n, totalLengthOut: nil, dataPointerOut: &data)
          == 0, let data
      else { continue }
      let pcm = UnsafeRawPointer(data).assumingMemoryBound(to: Int16.self)
      for j in stride(from: 0, to: n / 2, by: 3) {
        let i = Int((start + length * Double(j * 2) / Double(n)) / duration * Double(count))
        if samples.indices.contains(i) { samples[i] = max(samples[i], abs(Float(pcm[j])) / 32768) }
      }
    }
    return samples
  }
}
