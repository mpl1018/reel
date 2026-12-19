import AVFoundation
import XCTest

@testable import Reel

final class RangeWorkspaceTests: XCTestCase {
  func testBackwardsDragAndLegacyNote() throws {
    let n = try XCTUnwrap(Note.range(7, 0.507, duration: 6, fps: 24))
    XCTAssertEqual(n.at, 0.5)
    XCTAssertEqual(n.end, 6)
    XCTAssertNil(Note.range(1, 1.01, duration: 6, fps: 24))
    let point = ReelTests.fixture.notes[0]
    XCTAssertNil(try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(point)).end)
    var cut = ReelTests.fixture
    cut.notes = [n]
    try Project(name: "range", cuts: [cut]).validate()
    cut.notes[0].end = 0.5
    XCTAssertThrowsError(try Project(name: "range", cuts: [cut]).validate())
  }

  func testRangeRemapping() throws {
    var c = ReelTests.fixture
    c.notes = [Note(at: 1, end: 4)]
    var reversed = c
    try reversed.apply(Action(.reverseOrder), at: 0)
    XCTAssertEqual(reversed.notes.map(\.at), [4, 0])
    XCTAssertEqual(reversed.notes.map(\.end), [6, 1])
    XCTAssertNotEqual(reversed.notes[0].id, reversed.notes[1].id)
    try c.apply(Action(.speed, 2), at: 4)
    XCTAssertEqual(c.notes[0].end, 3.5)
    try c.apply(Action(.remove, 0, 2), at: 0)
    XCTAssertEqual(c.notes[0].at, 0)
    XCTAssertEqual(c.notes[0].end, 1.5)
    try c.apply(Action(.keep, 0.5, 1.25), at: 0)
    XCTAssertEqual(c.notes[0].end, 0.75)
    try c.apply(Action(.remove, 0, 0.75 - 0.125), at: 0)
    XCTAssertEqual(c.notes[0].end, 0.125)
  }

  func testRangeEditsOnlyAffectMarkedSpan() async throws {
    var cut = ReelTests.fixture
    cut.notes = [Note(at: 1, end: 4, text: "Mute just this part")]
    var action = Action(.mute)
    action.note = 1
    let result = try Suggestion(reply: "", actions: [action]).result(from: cut, at: 0)
    XCTAssertEqual(result.clips.map(\.muted), [false, true, true, false])
    XCTAssertEqual(result.clips.map(\.duration), [1, 2, 1, 2])
    action.kind = .speed
    action.a = 2
    let fast = try Suggestion(reply: "", actions: [action]).result(from: cut, at: 0)
    XCTAssertEqual(fast.duration, 4.5)
    XCTAssertEqual(fast.notes.first?.end, 2.5)
    let request = try await Assistant.makeRequest(
      connection: AIConnection(token: "mock", model: "test", plan: true),
      prompt: "Edit", cut: cut, notes: cut.notes, at: 1, movie: Movie.assemble(cut), frames: false,
      history: [])
    XCTAssertTrue(
      String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains("range [1.0, 4.0)"))
  }

  @MainActor func testEditableCopyAndLayeredReturn() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var c = ReelTests.fixture
    c.notes[0].end = 1.75
    c.layers = [LayerTrack(url: c.clips[0].url, video: true, at: 0.5)]
    let p = Project(name: "Test", cuts: [c])
    let handoff = Handoff(request: "", launch: false)
    XCTAssertTrue(handoff.fullProject)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let id = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id) }
    let file = root.appendingPathComponent("Source.reel")
    let workspace = try await SharedWorkspace.prepare(p, file: file, root: root, defaults: defaults)
    let dir = try await handoff.write(
      project: p, time: 0, notes: [c.notes[0]], root: workspace.sessions, token: UUID())
    let link = try handoff.link(folder: workspace.folder, session: dir)
    let query = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems)
    XCTAssertEqual(query.first(where: { $0.name == "path" })?.value, workspace.folder.path)
    XCTAssertTrue(
      query.contains { $0.name == "prompt" && $0.value?.contains("Sessions/V1") == true })
    let snapshot = try JSONDecoder().decode(
      Project.self, from: Data(contentsOf: workspace.folder.appendingPathComponent("Project.reel")))
    XCTAssertEqual(snapshot.cut.notes, c.notes)
    XCTAssertEqual(snapshot.cut.id, c.id)
    XCTAssertEqual(Set(snapshot.files).count, 2)
    XCTAssertTrue(
      snapshot.files.allSatisfy { $0.path.hasPrefix(workspace.folder.path + "/Media/") })
    _ = try await Movie.assemble(snapshot.cut)
    let info = try JSONDecoder().decode(
      Handoff.Context.self, from: Data(contentsOf: dir.appendingPathComponent("Context.json")))
    XCTAssertEqual(info.notes.first?.end, 1.75)
    let path = dir.appendingPathComponent("Tracks.json")
    try FileManager.default.copyItem(at: c.clips[1].url, to: dir.appendingPathComponent("ship.mp4"))
    let audio = try AVAudioFile(
      forWriting: dir.appendingPathComponent("voice.wav"),
      settings: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!.settings)
    let buf = try XCTUnwrap(
      AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4800))
    buf.frameLength = 4800
    try audio.write(from: buf)
    audio.close()
    let tracks = Handoff.TrackList(
      cutID: c.id,
      tracks: [
        .init(file: "ship.mp4", replace: c.layers[0].id),
        .init(file: "voice.wav", at: 1, gain: 0.7),
      ])
    try JSONEncoder().encode(tracks).write(to: path)
    XCTAssertEqual(Handoff.resultURL(for: dir.appendingPathComponent("Return.reelback")), path)
    let studio = Studio(restore: false)
    studio.project = p
    studio.excludedNotes = [c.notes[0].id]
    studio.setMovie(try await Movie.assemble(c), cut: c)
    try await studio.reviewReturn(path)
    let pending = try XCTUnwrap(studio.proposal)
    XCTAssertEqual(pending.layers.map(\.video), [true, false])
    XCTAssertEqual(pending.layers[0].at, 0.5)
    XCTAssertEqual(pending.layers[1].gain, 0.7)
    XCTAssertEqual(pending.clips, c.clips)
    XCTAssertEqual(studio.project?.cut, c)
    studio.compare(true, discard: true)
    await studio.operation?.value
    XCTAssertFalse(FileManager.default.fileExists(atPath: pending.layers[0].url.path))
    try await studio.reviewReturn(path)
    studio.apply()
    let retained = studio.cut.layers[0].url.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: retained) }
    XCTAssertEqual(studio.project?.cuts.count, 2)
    XCTAssertEqual(studio.cut.notes, c.notes)
    XCTAssertTrue(studio.excludedNotes.contains(c.notes[0].id))
    XCTAssertEqual(studio.cut.layers.count, 2)
    XCTAssertTrue(FileManager.default.fileExists(atPath: studio.cut.layers[1].url.path))
    studio.undo()
    await studio.operation?.value
    XCTAssertEqual(studio.cut, c)
  }

  func testEditableCopyIncludesGeneratedBlenderScene() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: Drawing.directory, withIntermediateDirectories: true)
    var cut = ReelTests.fixture
    let file = Drawing.directory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { Drawing.deleteTemp(file) }
    try fm.copyItem(at: cut.clips[0].url, to: file)
    let data = Data("test".utf8)
    try data.write(to: file.deletingPathExtension().appendingPathExtension("blend"))
    let art = Artwork(title: "Ship", start: 0, end: 1, code: "", renderer: "blender")
    cut.layers = [LayerTrack(url: file, video: true, at: 0, artwork: art)]
    let id = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
    defer { defaults.removePersistentDomain(forName: id) }
    let workspace = try await SharedWorkspace.prepare(
      Project(name: "Blender", cuts: [cut]),
      file: root.appendingPathComponent("Original.reel"), root: root, defaults: defaults)
    let snapshot = try JSONDecoder().decode(
      Project.self, from: Data(contentsOf: workspace.folder.appendingPathComponent("Project.reel")))
    let sidecar = snapshot.cut.layers[0].url.deletingPathExtension().appendingPathExtension("blend")
    XCTAssertTrue(sidecar.path.hasPrefix(workspace.folder.path + "/Media/"))
    XCTAssertEqual(try Data(contentsOf: sidecar), data)
  }

  func testReturnRejectsWrongVersionAndNonlocalPaths() async throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let cut = ReelTests.fixture
    let path = dir.appendingPathComponent("Tracks.json")
    let target = dir.appendingPathComponent("imports")
    try fm.createSymbolicLink(
      at: dir.appendingPathComponent("link.mp4"), withDestinationURL: cut.clips[0].url)
    try fm.copyItem(at: cut.clips[0].url, to: dir.appendingPathComponent("ok.mp4"))
    for name in ["../bad.mp4", "link.mp4", "ok.mp4"] {
      let list = Handoff.TrackList(
        cutID: name == "ok.mp4" ? UUID() : cut.id,
        tracks: [.init(file: "ok.mp4"), .init(file: name)])
      try JSONEncoder().encode(list).write(to: path)
      do {
        _ = try await Handoff.importTracks(path, onto: cut, root: target)
        XCTFail("Accepted invalid track")
      } catch is Problem {}
    }
    XCTAssertTrue(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
  }
}
