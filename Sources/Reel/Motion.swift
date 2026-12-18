import Foundation

enum SceneEffect: String, Codable {
  case strike, lightning, burst, sun
  var label: String {
    switch self {
    case .strike: return "Lightning and burst"
    case .lightning: return "Lightning"
    case .burst: return "Burst"
    case .sun: return "Sunrise"
    }
  }
  var destroysObject: Bool { self == .strike || self == .burst }
}

// Note numbers reference the complete list visible when the request was sent.
struct EffectChange: Codable {
  let kind: SceneEffect
  var note: Int?
  var target: Double?
  var remove: Bool?
}

struct SceneEvent: Codable, Equatable {
  let kind: SceneEffect
  let frame: Int
  var x: Double?
  var z: Double?
  var time: Double { Double(frame) / 24 }
  var title: String { kind.label + " · " + clock(time) }
}

struct Motion: Codable, Equatable {
  // Template samples are numbered 1...72. Timeline indices start at zero.
  var frames: [Int]
  var events: [SceneEvent]
  var valid: Bool {
    (1...360).contains(frames.count) && frames.allSatisfy { (1...72).contains($0) }
      && events.count <= 3 && Set(events.map(\.kind)).count == events.count
      && events.filter { $0.kind.destroysObject }.count <= 1
      && events.filter { $0.kind == .strike || $0.kind == .lightning }.count <= 1
      && events.allSatisfy {
        frames.indices.contains($0.frame) && abs($0.x ?? 0) <= 5 && abs($0.z ?? 0) <= 3
      }
  }
  static func timeline(_ cut: Cut) throws -> Motion {
    guard cut.duration > 0, cut.duration <= 15, let first = cut.clips.first,
      cut.clips.allSatisfy({
        $0.url == first.url && $0.motion == first.motion && $0.muted == first.muted
          && $0.detached == first.detached
      })
    else {
      throw Problem("Use a single scene up to 15 seconds long with consistent audio settings.")
    }
    let base = first.motion ?? Motion(frames: Array(1...72), events: [])
    guard base.valid else { throw Problem("Invalid saved scene.") }
    var samples = [Int]()
    var events = [SceneEvent]()
    var start = 0.0
    for clip in cut.clips {
      for event in base.events
      where event.time >= clip.start && event.time < clip.start + clip.length {
        let at = start + (event.time - clip.start) / clip.speed
        events.append(
          SceneEvent(kind: event.kind, frame: Int((at * 24).rounded()), x: event.x, z: event.z))
      }
      start += clip.duration
    }
    for i in 0..<max(1, Int((cut.duration * 24).rounded())) {
      let t = Double(i) / 24
      let k = cut.index(t)
      let clip = cut.clips[k]
      let src = clip.start + (t - cut.offset(k)) * clip.speed
      guard src >= -0.001, src < Double(base.frames.count) / 24 + 0.001 else {
        throw Problem("This clip falls outside the original scene.")
      }
      samples.append(base.frames[min(base.frames.count - 1, Int(src * 24 + 0.00001))])
    }
    let result = Motion(frames: samples, events: events)
    guard result.valid else { throw Problem("Some events are duplicated or outside the scene.") }
    return result
  }

  mutating func change(
    _ commands: [EffectChange], on cut: Cut, selected: [Note], playhead: Double,
    extend: Double
  ) throws {
    guard commands.count <= 6, (0...3).contains(extend) else {
      throw Problem("You can extend a scene by up to 3 seconds.")
    }
    let count = frames.count
    for command in commands {
      var note: Note?
      if let n = command.note {
        guard n > 0, n <= cut.notes.count, selected.contains(cut.notes[n - 1]) else {
          throw Problem("The response refers to a note that wasn’t sent.")
        }
        note = cut.notes[n - 1]
      }
      events.removeAll { $0.kind == command.kind }
      if command.remove == true { continue }
      let at = note?.at ?? command.target ?? playhead
      guard at >= 0, at <= cut.duration + 0.001 else {
        throw Problem("The effect falls outside the video.")
      }
      let frame = min(count - 1, Int((at * 24).rounded()))
      let rect = command.kind == .sun ? note?.rect : nil
      let event = SceneEvent(
        kind: command.kind, frame: frame,
        x: rect.map { (Double($0.midX) - 0.5) * 10 },
        z: rect.map { (0.5 - Double($0.midY)) * 5.625 })
      events.append(event)
    }
    events.sort { $0.frame < $1.frame }
    frames += Array(repeating: frames.last ?? 72, count: Int((extend * 24).rounded()))
    guard valid else {
      throw Problem(
        "Use one lightning strike, one burst and one sunrise in a scene of up to 15 seconds.")
    }
    for event in events where event.frame + (event.kind == .sun ? 12 : 5) > frames.count {
      throw Problem(
        "There’s no time for the last effect. Extend the ending by a second or move the note earlier."
      )
    }
  }
}

struct ScenePlan {
  let version: Int
  let parts: [Part]
  let motion: Motion
  let previewTime: Double
  let title: String

  func result(on cut: Cut, file: URL) -> Cut {
    var next = cut
    next.clips = [
      Clip(
        url: file, length: Double(motion.frames.count) / 24, muted: cut.clips[0].muted,
        detached: cut.clips[0].detached, sceneVersion: version, parts: parts, motion: motion)
    ]
    next.title = title
    return next
  }
}

extension Suggestion {
  func validateCoverage(cut: Cut, notes: [Note], notesOnly: Bool) throws {
    let ids = Set(notes.map(\.id))
    let selected = Set(cut.notes.indices.filter { ids.contains(cut.notes[$0].id) }.map { $0 + 1 })
    var covered = Set(actions.compactMap(\.note) + (effects ?? []).compactMap(\.note))
    covered.formUnion(artwork?.notes ?? [])
    if object3D?.isEmpty == false, let n = objectNote { covered.insert(n) }
    guard covered.isSubset(of: selected) else {
      throw Problem("The AI used an unselected note.")
    }
    if let missing = unsupported, !missing.isEmpty {
      throw Problem("No changes. " + missing)
    }
    if notesOnly,
      artwork != nil || !actions.isEmpty || object3D?.isEmpty == false || effects?.isEmpty == false
    {
      let missing = selected.subtracting(covered).sorted()
      if !missing.isEmpty {
        throw Problem(
          "Missing edits for notes " + missing.map(String.init).joined(separator: ", ")
            + ". Your timeline is unchanged. Edit the message or deselect those notes.")
      }
    }
  }

  func scenePlan(on cut: Cut, notes: [Note], playhead: Double) throws -> ScenePlan? {
    let commands = effects ?? []
    let replacement = object3D?.isEmpty == false
    guard replacement || !commands.isEmpty else {
      if (extend ?? 0) != 0 { throw Problem("Extending a scene requires an effect.") }
      return nil
    }
    guard actions.isEmpty else {
      throw Problem("Request the scene effect and the cut in separate messages.")
    }
    guard let version = SceneRender.source(cut) else {
      throw Problem("These effects require the editable Low Tide scene.")
    }
    let parts = (replacement ? object3D : cut.clips[0].parts) ?? []
    if !parts.isEmpty { try SceneRender.validate(parts) }
    let base = try Motion.timeline(cut)
    var motion = base
    try motion.change(commands, on: cut, selected: notes, playhead: playhead, extend: extend ?? 0)
    let added = motion.events.filter { !base.events.contains($0) }
    let changed = parts != (cut.clips[0].parts ?? [])
    guard changed || motion.events != base.events else {
      throw Problem("This version already includes those edits. Move the note or request another effect.")
    }
    var labels = changed ? ["Replace 3D object"] : []
    labels += commands.filter { $0.remove == true }.map { "Remove " + $0.kind.label.lowercased() }
    labels += added.map(\.title)
    return ScenePlan(
      version: version, parts: parts, motion: motion,
      previewTime: max(0, (added.first?.time ?? playhead) - 0.35),
      title: labels.joined(separator: " · "))
  }
}
