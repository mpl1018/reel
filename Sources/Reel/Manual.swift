import AVFoundation
import SwiftUI

enum TimelineTarget: Equatable {
  case video(UUID)
  case voice(UUID)
  case layer(UUID)
  case music
}

enum TrimCommand {
  case split, start, end, delete, mute, detach
  var title: String {
    switch self {
    case .split: return "Split Here"
    case .start: return "Trim Start to Here"
    case .end: return "Trim End to Here"
    case .delete: return "Delete"
    case .mute: return "Mute"
    case .detach: return "Detach Audio"
    }
  }
}

extension LayerTrack {
  // A trim moves the in point of the source as well as the start of the region.
  func pieces(_ edit: TrimCommand, at t: Double) throws -> [LayerTrack] {
    guard let span, let sourceIn else { throw Problem("Couldn’t determine the duration.") }
    let before = t - at
    let after = span - before
    guard before >= 0.001, after >= 0.001 else { throw Problem("Select a point inside the clip.") }
    var left = self
    var right = self
    left.span = before
    right.at = t
    right.sourceIn = sourceIn + before * (playbackRate ?? 1)
    right.span = after
    switch edit {
    case .start: return [right]
    case .end: return [left]
    case .split:
      right.id = UUID()
      return [left, right]
    default: throw Problem("Invalid trim.")
    }
  }
}

extension Studio {
  func splitHere() {
    guard canEdit, !cut.clips.isEmpty else { return }
    let id = cut.clips[cut.index(time)].id
    edit(selection ?? .video(id), .split, at: time)
  }
  func deleteSelection() {
    if let selection { edit(selection, .delete, at: time) }
  }
  func edit(_ target: TimelineTarget, _ command: TrimCommand, at t: Double) {
    guard canEdit, let movie, !cut.clips.isEmpty else { return }
    var c = cut
    var title = command.title
    var cursor = t
    do {
      switch target {
      case .video(let id), .voice(let id):
        guard let i = c.clips.firstIndex(where: { $0.id == id }) else { return }
        let a = c.offset(i)
        let b = c.offset(i + 1)
        if command == .mute {
          c.clips[i].muted.toggle()
          title = c.clips[i].muted ? "Mute clip" : "Unmute"
        } else if command == .detach || target == .voice(id) {
          guard let audio = movie.audioRegions[id] else { return }
          c.clips[i].detached = true
          c.clips[i].muted = true
          switch command {
          case .delete: title = "Remove clip audio"
          case .detach: c.layers.append(audio)
          default:
            c.layers += try audio.pieces(command, at: t)
            title = command == .split ? "Split audio only" : "Trim audio only"
          }
        } else if command == .split {
          guard t > a, t < b else { throw Problem("Move the playhead inside the clip.") }
          try c.apply(Action(.split, t), at: t)
          title = "Split clip"
        } else {
          let from = command == .end ? t : a
          let to = command == .start ? t : b
          guard a <= from, from < to, to <= b else {
            throw Problem("Move the playhead inside the clip.")
          }
          if command == .delete && c.clips.count == 1 {
            c.clips = []
            c.notes = []
            c.handledNotes = nil
          } else {
            try c.apply(Action(.remove, from, to), at: from)
          }
          cursor = from
          if command == .delete { title = "Delete clip" }
        }
      case .music:
        guard let url = c.music else { return }
        if command == .mute {
          if c.gain > 0 {
            c.gainBeforeMute = c.gain
            c.gain = 0
          } else {
            c.gain = c.gainBeforeMute ?? 0.35
          }
          title = "Music volume"
        } else {
          let track = LayerTrack(
            url: url, video: false, at: 0, gain: c.gain, sourceIn: movie.musicStart,
            span: movie.musicLength)
          if command != .delete { c.layers += try track.pieces(command, at: t) }
          c.music = nil
        }
      case .layer(let id):
        guard let i = c.layers.firstIndex(where: { $0.id == id }) else { return }
        var track = c.layers[i]
        switch command {
        case .delete:
          c.layers.remove(at: i)
          title = "Delete track"
        case .mute:
          c.layers[i].muted.toggle()
          title = c.layers[i].muted ? "Mute track" : "Unmute"
        case .detach:
          guard let audio = movie.audioRegions[id] else { return }
          c.layers[i].detached = true
          c.layers[i].muted = true
          c.layers.append(audio)
        default:
          track.sourceIn = movie.layerStarts[id]
          track.span = movie.lengths[id]
          let parts = try track.pieces(command, at: t)
          c.layers.replaceSubrange(i...i, with: parts)
        }
      }
      if c.layers.count > cut.layers.count { tracksOpen = true }
      commit(c, title: title, at: cursor)
    } catch { problem = error.localizedDescription }
  }
}

// AppKit supplies the exact secondary-click position, including after scrolling
// or zooming. Left drags and file drops remain with the SwiftUI timeline.
struct ClipMenu: NSViewRepresentable {
  let studio: Studio
  let target: TimelineTarget
  let start: Double
  let length: Double
  func makeNSView(context: Context) -> HitArea { HitArea() }
  func updateNSView(_ view: HitArea, context: Context) {
    view.studio = studio
    view.target = target
    view.start = start
    view.length = length
  }
  final class HitArea: NSView {
    weak var studio: Studio?
    var target: TimelineTarget?
    var start = 0.0, length = 0.0
    override func hitTest(_ point: NSPoint) -> NSView? {
      guard let e = NSApp.currentEvent,
        e.type == .rightMouseDown
          || (e.type == .leftMouseDown && e.modifierFlags.contains(.control))
      else { return nil }
      return super.hitTest(point)
    }
    override func mouseDown(with event: NSEvent) { rightMouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) {
      guard let s = studio, let target, s.canEdit, length > 0, bounds.width > 0 else { return }
      let x = convert(event.locationInWindow, from: nil).x
      let raw = start + length * x / bounds.width
      let t = max(start, min(start + length - 0.00001, (raw * s.rate).rounded() / s.rate))
      s.pause()
      window?.makeFirstResponder(nil)
      s.selection = target
      s.seek(t)
      let menu = NSMenu()
      menu.autoenablesItems = false
      func item(_ cmd: TrimCommand, _ label: String? = nil, _ icon: String, enabled: Bool = true) {
        let action = MenuAction(
          title: label ?? cmd.title, action: #selector(MenuAction.run), keyEquivalent: "")
        action.callback = { [weak s] in s?.edit(target, cmd, at: t) }
        action.target = action
        action.isEnabled = enabled
        action.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        menu.addItem(action)
      }
      var sound = false
      var muted = false
      var detach = false
      var audioOnly = false
      let c = s.cut
      switch target {
      case .video(let id), .voice(let id):
        guard let clip = c.clips.first(where: { $0.id == id }) else { return }
        sound = s.movie?.audioRegions[id] != nil
        muted = clip.muted
        detach = sound
        audioOnly = target == .voice(id)
      case .music:
        sound = true
        muted = c.gain == 0
        audioOnly = true
      case .layer(let id):
        guard let l = c.layers.first(where: { $0.id == id }) else { return }
        detach = s.movie?.audioRegions[id] != nil
        sound = detach || !l.video
        muted = l.muted
        audioOnly = !l.video
      }
      let inside = t - start >= 0.04 && start + length - t >= 0.04
      item(.split, "Split Here  ·  " + clock(t), "scissors", enabled: inside)
      item(.start, nil, "arrow.right.to.line", enabled: inside)
      item(.end, nil, "arrow.left.to.line", enabled: inside)
      if sound {
        menu.addItem(.separator())
        if detach { item(.detach, nil, "waveform") }
        item(
          .mute, muted ? "Unmute" : "Mute", muted ? "speaker.wave.2" : "speaker.slash")
      }
      menu.addItem(.separator())
      item(.delete, audioOnly ? "Delete Audio" : "Delete clip", "trash")
      NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
  }
  final class MenuAction: NSMenuItem {
    var callback: (() -> Void)?
    @objc func run() { callback?() }
  }
}
