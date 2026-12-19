import AVFoundation
import SwiftUI

struct Editor: View {
  @EnvironmentObject var s: Studio
  @FocusState private var writing: Bool
  @State private var viewerScale = 1.0
  var body: some View {
    VStack(spacing: 0) {
      bar
      HStack(spacing: 10) {
        if s.libraryOpen { MediaLibrary() }
        if s.cut.clips.isEmpty {
          VStack(spacing: 12) {
            Text("Add a video to the timeline").font(.headline)
            Text("Click + in Media or drag a video here.").foregroundStyle(.secondary)
            Button("Import Video…") { s.chooseFiles(new: false) }
          }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
            surface, in: .rect(cornerRadius: 10))
        } else {
          Stage(zoom: viewerScale).clipShape(.rect(cornerRadius: 10))
        }

      }.padding(.horizontal, 18)
      controls.padding(.vertical, 5)
      Timeline().padding(.horizontal, 18)
      Composer(writing: $writing).disabled(s.cut.clips.isEmpty).padding(.top, 12).padding(
        .bottom, 18
      ).padding(.horizontal, 24)
    }
    .onChange(of: s.focusInput) { _, _ in writing = true }
    .onChange(of: s.annotating) { _, on in if on { writing = false } }
  }
  var bar: some View {
    HStack(spacing: 5) {
      Color.clear.frame(width: 73)
      Tool("chevron.left", "Projects") { s.home() }.disabled(!s.canEdit)
      Button(s.project?.name ?? "") { s.sheet = .rename }.font(.system(size: 13, weight: .semibold))
        .lineLimit(1).buttonStyle(.plain)
      Menu {
        if let p = s.project {
          ForEach(p.cuts.indices.reversed(), id: \.self) { i in
            let parent = p.parentIndex(of: i).map { "  ·  from V\($0+1)" } ?? ""
            let label =
              "V\(i+1)   \(p.cuts[i].versionTitle)  ·  \(clock(p.cuts[i].duration))\(parent)"
            Button {
              s.select(i)
            } label: {
              if i == p.active { Label(label, systemImage: "checkmark") } else { Text(label) }
            }.disabled(i == p.active)
          }
        }
      } label: {
        Text("V\((s.project?.active ?? 0)+1)").font(.caption).foregroundStyle(.secondary)
      }
      .fixedSize().menuStyle(.borderlessButton).disabled(!s.canEdit).help(
        "Switch versions without losing any edits")
      Tool("arrow.uturn.backward", "Undo version   ⌘Z") { s.undo() }
        .disabled(!s.canEdit || s.previousIndex == nil)
      Tool("arrow.uturn.forward", "Redo version   ⇧⌘Z") { s.undo(redo: true) }
        .disabled(!s.canEdit || s.nextIndex == nil)
      Spacer()
      Button {
        s.libraryOpen.toggle()
      } label: {
        Label("Media", systemImage: "rectangle.stack").foregroundStyle(
          s.libraryOpen ? accent : .primary)
      }.buttonStyle(.plain)
      Tool("plus", "Import media   ⌘I") { s.importMedia() }.disabled(!s.canEdit)
      Tool("command", "Reel commands   ⌘K / ⌃K") { s.openPalette() }.disabled(
        !s.canOpenPalette)
      Divider().frame(height: 15).padding(.horizontal, 5)
      Button {
        s.openProjectChat()
      } label: {
        Label("Open in Codex", systemImage: "arrow.up.right").font(
          .system(size: 12, weight: .medium))
      }.buttonStyle(.plain).fixedSize().padding(.horizontal, 7).disabled(
        !s.canEdit || s.cut.clips.isEmpty)
      Menu {
        Button("Share with ChatGPT…") {
          s.pause()
          s.sheet = .handoff
        }
        Button("Export Video…") { s.sheet = .export }
        Button("Save Review with Notes…") { s.export(review: true) }.disabled(
          s.cut.notes.isEmpty)
        Divider()
        Button("Save Project As…") { s.saveAs() }
      } label: {
        Label("Export", systemImage: "square.and.arrow.up").font(
          .system(size: 12, weight: .medium)
        ).labelStyle(.titleAndIcon)
      }
      .menuStyle(.borderlessButton).tint(.white).fixedSize().padding(.horizontal, 10).frame(
        height: 28
      ).background(.white.opacity(0.09), in: .rect(cornerRadius: 7)).disabled(
        !s.canEdit || s.cut.clips.isEmpty)
    }.padding(.trailing, 18).frame(height: 56)
  }
  var controls: some View {
    ZStack {
      HStack(spacing: 4) {
        Text(clock(s.time)).foregroundStyle(.primary)
        Text("/   " + clock(s.duration)).foregroundStyle(.secondary)

        Menu {
          ForEach([1.0, 1.25, 1.5, 2, 3], id: \.self) { value in
            Button(value == 1 ? "Fit to Viewer" : "\(Int(value*100)) %") { viewerScale = value }
          }
        } label: {
          Text(viewerScale == 1 ? "Fit" : "\(Int(viewerScale*100)) %")
        }.fixedSize().menuStyle(.borderlessButton).help("Viewer zoom")
        Spacer()
        Tool("scissors", "Split at playhead   ⌘B") { s.splitHere() }.disabled(
          !s.canEdit || s.duration == 0)
        Tool("pencil.tip", "Mark an area   A", on: s.annotating) {
          s.pause()
          s.annotating.toggle()
        }.disabled(!s.canEdit || s.duration == 0)
        Tool("rectangle.split.3x1", "Show or hide tracks", on: s.tracksOpen) {
          s.tracksOpen.toggle()
        }
        Divider().frame(height: 14)
        Tool("minus.magnifyingglass", "Zoom out of timeline   ⌘−") { s.zoomTimeline(0.5) }
          .disabled(s.zoom == 1)
        Slider(value: Binding(get: { log2(s.zoom) }, set: { s.zoom = pow(2, $0) }), in: 0...5)
          .controlSize(.small).frame(width: 75).help("Timeline zoom")
        Tool("plus.magnifyingglass", "Zoom in on timeline   ⌘+") { s.zoomTimeline(2) }.disabled(
          s.zoom == 32)
        Tool("arrow.left.and.right.square", "Fit timeline   ⇧Z") { s.zoom = 1 }
      }.font(.system(size: 11, weight: .medium, design: .monospaced))
      HStack(spacing: 5) {
        Tool("backward.end.fill", "Previous cut") { s.moveBoundary(false) }
        Tool("backward.frame.fill", "Previous frame") { s.step(-1) }
        Button(action: {
          writing = false
          s.toggle()
        }) {
          Image(systemName: s.playing ? "pause.fill" : "play.fill").font(.system(size: 18)).frame(
            width: 32, height: 32)
        }.buttonStyle(.plain).help("Play or pause · Space")
        Tool("forward.frame.fill", "Next frame") { s.step(1) }
        Tool("forward.end.fill", "Next cut") { s.moveBoundary(true) }
      }.disabled(s.draft != nil)
    }.padding(.horizontal, 26)
  }
}
final class FilmView: NSView {
  let film = AVPlayerLayer()
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer = film
    film.videoGravity = .resizeAspect
  }
  required init?(coder: NSCoder) { fatalError() }
}
struct Player: NSViewRepresentable {
  let player: AVPlayer
  func makeNSView(context: Context) -> FilmView {
    let v = FilmView(frame: .zero)
    v.film.player = player
    return v
  }
  func updateNSView(_ v: FilmView, context: Context) {}
}
struct Stage: View {
  @EnvironmentObject var s: Studio
  let zoom: CGFloat
  @State var drawing: CGRect?
  var body: some View {
    GeometryReader { geo in
      let w = min(geo.size.width, geo.size.height * s.aspect)
      let h = w / s.aspect
      ZStack(alignment: .topLeading) {
        Player(player: s.player)
        ForEach(Array(s.cut.notes.enumerated()), id: \.element.id) { i, n in
          if abs(n.at - s.time) < 0.55 / s.rate, let r = n.rect, n.id != s.draft?.id {
            marker(r, w, h, "\(i+1)")
          }
        }
        if let r = drawing ?? s.draft?.rect { marker(r, w, h, "") }
      }
      .frame(width: w, height: h).clipShape(.rect(cornerRadius: 6)).contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0).onChanged { v in
          guard s.canEdit else { return }
          if s.annotating || abs(v.translation.width) + abs(v.translation.height) > 5 {
            s.pause()
            let x1 = min(1, max(0, v.startLocation.x / w))
            let y1 = min(1, max(0, v.startLocation.y / h))
            let x2 = min(1, max(0, v.location.x / w))
            let y2 = min(1, max(0, v.location.y / h))
            drawing = CGRect(
              x: min(x1, x2), y: min(y1, y2), width: abs(x1 - x2), height: abs(y1 - y2))
          }
        }.onEnded { v in
          guard s.canEdit else {
            drawing = nil
            return
          }
          if var r = drawing {
            if r.width < 0.015 || r.height < 0.015 {
              r = CGRect(
                x: max(0, min(0.94, r.minX - 0.03)), y: max(0, min(0.9, r.minY - 0.05)),
                width: 0.06, height: 0.1)
            }
            drawing = nil
            s.annotate(r)
          } else {
            NSApp.keyWindow?.makeFirstResponder(nil)
            s.toggle()
          }
        }
      )
      .scaleEffect(zoom)
      .position(x: geo.size.width / 2, y: geo.size.height / 2)
      if let note = s.draft, let rect = note.rect {
        let layout = FrameNoteLayout(
          rect: rect, video: CGSize(width: w, height: h), viewer: geo.size, zoom: zoom)
        FrameNote(note: note)
          .frame(width: layout.frame.width)
          .position(x: layout.frame.midX, y: layout.frame.midY)
      }
    }.background(Color(white: 0.045), in: .rect(cornerRadius: 10))
      .overlay(alignment: .top) {
        if s.annotating {
          Text("Mark an area · Esc to exit").padding(8).background(
            .ultraThinMaterial, in: .capsule
          ).padding(.top, 12)
        }
      }
  }
  func marker(_ rect: CGRect, _ w: CGFloat, _ h: CGFloat, _ label: String) -> some View {
    RoundedRectangle(cornerRadius: 4).stroke(accent, lineWidth: 2)
      .frame(width: w * rect.width, height: h * rect.height)
      .overlay(alignment: .topLeading) {
        if !label.isEmpty {
          Text(label).font(.caption.bold()).frame(width: 18, height: 18).background(
            accent, in: .circle)
        }
      }
      .offset(x: rect.minX * w, y: rect.minY * h)
  }
}
