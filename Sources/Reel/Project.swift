import CoreGraphics
import Foundation

struct Clip: Codable, Equatable, Identifiable {
  var id = UUID()
  var url: URL
  var start = 0.0
  var length: Double
  var speed = 1.0
  var muted = false
  var detached: Bool?
  var sceneVersion: Int?
  var parts: [Part]?
  var motion: Motion?
  var duration: Double { length / speed }
  var name: String { url.deletingPathExtension().lastPathComponent }
}
struct Note: Codable, Equatable, Identifiable {
  var id = UUID()
  var at: Double
  var rect: CGRect?
  var text = ""
}
struct Cut: Codable, Equatable, Identifiable {
  var id = UUID()
  var clips = [Clip]()
  var notes = [Note]()
  var extraTracks: [LayerTrack]?
  var music: URL?
  var gain = 0.35
  var gainBeforeMute: Double?
  var title = "Original"
  var parent: UUID?
  var handledNotes: [UUID]?
  var versionTitle: String {
    if title.hasPrefix("Velocidad del plano ×"),
      let a = Double(title.dropFirst("Velocidad del plano ×".count))
    {
      return Action(.speed, a).description
    }
    return title
  }
  var duration: Double { clips.reduce(0) { $0 + $1.duration } }
  func index(_ time: Double) -> Int {
    var end = 0.0
    for (i, c) in clips.enumerated() {
      end += c.duration
      if time < end - 0.00001 { return i }
    }
    return max(0, clips.count - 1)
  }
  func offset(_ i: Int) -> Double { clips.prefix(i).reduce(0) { $0 + $1.duration } }

  // Work in seconds in the timeline. Clip offsets and lengths are source seconds.
  func slice(_ from: Double, _ to: Double) -> [Clip] {
    var position = 0.0
    return clips.compactMap { clip in
      defer { position += clip.duration }
      let a = max(0, from - position)
      let b = min(clip.duration, to - position)
      guard b - a > 0.0001 else { return nil }
      var part = clip
      part.id = UUID()
      part.start += a * clip.speed
      part.length = (b - a) * clip.speed
      return part
    }
  }

  mutating func apply(_ action: Action, at time: Double) throws {
    let d = duration
    guard !clips.isEmpty, d > 0, time.isFinite, action.a.isFinite, action.b.isFinite else {
      throw Problem("No video.")
    }
    let i = index(time)
    switch action.kind {
    case .keep, .remove:
      let a = action.a
      let b = action.b
      guard a >= 0, b <= d + 0.0001, b > a else {
        throw Problem("This range falls outside the timeline.")
      }
      let keep = action.kind == .keep
      let pieces = keep ? slice(a, b) : slice(0, a) + slice(b, d)
      guard pieces.reduce(0.0, { $0 + $1.duration }) >= 0.04 else {
        throw Problem("This cut would leave the timeline empty.")
      }
      clips = pieces
      notes = notes.compactMap { n in
        let inside = n.at >= a && n.at < b
        if inside != keep { return nil }
        var x = n
        x.at -= keep ? a : (n.at >= b ? b - a : 0)
        return x
      }
    case .split:
      let t = action.a
      guard t > 0, t < d, t - offset(index(t)) >= 0.04, offset(index(t) + 1) - t >= 0.04 else {
        throw Problem("Select a point inside the clip.")
      }
      clips = slice(0, t) + slice(t, d)
    case .speed:
      guard (0.25...4.0).contains(action.a) else {
        throw Problem("Choose a speed between 0.25× and 4×.")
      }
      let a = offset(i)
      let b = offset(i + 1)
      let factor = clips[i].speed / action.a
      for j in notes.indices where notes[j].at > a {
        notes[j].at += (min(notes[j].at, b) - a) * (factor - 1)
      }
      clips[i].speed = action.a
    case .mute: clips[i].muted = true
    case .sound:
      guard clips[i].detached != true else {
        throw Problem("The clip’s audio is detached. Unmute its track or undo the change.")
      }
      clips[i].muted = false
    case .music:
      guard music != nil, (0...1).contains(action.a) else {
        throw Problem("Add music and choose a volume from 0 to 100%.")
      }
      gain = action.a
    case .reverseOrder:
      for j in notes.indices {
        let t = notes[j].at
        let k = index(t)
        notes[j].at = d - offset(k + 1) + (t - offset(k))
      }
      clips.reverse()
    }
  }
}
struct Project: Codable {
  var name: String
  var cuts: [Cut]
  var active = 0
  var library: [URL]?
  var cut: Cut {
    get { cuts[active] }
    set { cuts[active] = newValue }
  }
  // Earlier documents stored cuts in creation order, without parent IDs.
  func parentIndex(of index: Int) -> Int? {
    guard cuts.indices.contains(index), index > 0 else { return nil }
    guard let parent = cuts[index].parent else { return index - 1 }
    return cuts[..<index].firstIndex { $0.id == parent }
  }
  func validate() throws {
    guard cuts.indices.contains(active), cuts.contains(where: { !$0.clips.isEmpty }),
      (library ?? []).allSatisfy(\.isFileURL),
      cuts.allSatisfy({ c in
        c.duration.isFinite && c.duration <= 864000 && (!c.clips.isEmpty || c.notes.isEmpty)
          && c.clips.allSatisfy {
            ($0.motion?.valid ?? true)
              && ($0.parts.map { $0.count <= 72 && $0.allSatisfy(\.valid) } ?? true)
              && $0.url.isFileURL
              && $0.start >= 0 && $0.length > 0 && (0.25...4).contains($0.speed)
          } && (c.music?.isFileURL ?? true) && (0...1).contains(c.gain)
          && (0...1).contains(c.gainBeforeMute ?? 0)
          && c.layers.allSatisfy {
            $0.url.isFileURL && (0...864000).contains($0.at) && (0...1).contains($0.gain)
              && ($0.sourceIn.map { (0...8_640_000).contains($0) } ?? true)
              && ($0.span.map { $0 > 0 && $0 <= 864000 } ?? true)
              && (0.25...4).contains($0.playbackRate ?? 1)
          }
          && c.notes.allSatisfy { $0.at >= 0 && $0.at <= c.duration + 0.001 }
      })
    else { throw Problem("Invalid project.") }
  }
}
struct Problem: LocalizedError {
  var errorDescription: String?
  init(_ text: String) { errorDescription = text }
}
enum Operation: String, Codable {
  case keep, remove, split, speed, mute, sound, music, reverseOrder
}
struct Action: Codable {
  var kind: Operation
  var a = 0.0
  var b = 0.0
  var target: Double?
  var note: Int?
  init(_ k: Operation, _ a: Double = 0, _ b: Double = 0) {
    kind = k
    self.a = a
    self.b = b
  }
  var description: String {
    switch kind {
    case .keep: return "Keep \(clock(a)) – \(clock(b))"
    case .remove: return "Remove \(clock(a)) – \(clock(b))"
    case .speed:
      return "Clip speed ×\(a.formatted(.number.precision(.fractionLength(0...2))))"
    case .split: return "Split at \(clock(a))"
    case .music: return "Music at \(Int((a*100).rounded()))%"
    case .mute: return "Mute clip"
    case .sound: return "Unmute"
    case .reverseOrder: return "Reverse clip order"
    }
  }
}
func clock(_ value: Double) -> String {
  let ms = Int((min(8_640_000, max(0, value)) * 100).rounded(.toNearestOrAwayFromZero))
  return String(format: "%02d:%02d.%02d", ms / 6000, ms / 100 % 60, ms % 100)
}
