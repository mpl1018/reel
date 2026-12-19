import AVFoundation
import XCTest

@testable import Reel

final class ContinuityTests: XCTestCase {
  func testResultFilenames() {
    let folder = URL(fileURLWithPath: "/tmp/Video")
    for (shortcut, result) in [
      ("Volver.reelback", "Resultado.mp4"), ("Return.reelback", "Result.mp4"),
    ] {
      XCTAssertEqual(
        Handoff.resultURL(for: folder.appendingPathComponent(shortcut)),
        folder.appendingPathComponent(result))
    }
  }

  func testDesktopLink() throws {
    let path = URL(fileURLWithPath: "/tmp/Prueba de +, año & V3 #3")
    let question = "Web C++ & café #3? un 50% + imagen"
    let link = try Handoff(request: question, launch: true, fullProject: false).link(
      folder: path, session: path)
    let parts = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false))
    XCTAssertEqual(parts.scheme, "codex")
    XCTAssertEqual(parts.host, "threads")
    XCTAssertEqual(parts.path, "/new")
    let items = try XCTUnwrap(parts.queryItems)
    XCTAssertEqual(items.count, 2)
    XCTAssertEqual(items.first(where: { $0.name == "path" })?.value, path.path)
    XCTAssertEqual(items.first(where: { $0.name == "prompt" })?.value, question)
    XCTAssertFalse(link.absoluteString.contains("+"))
  }

  func testRenderedFolderAndPrivateReturn() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let id = UUID()
    let suite = id.uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    var cut = ReelTests.fixture
    cut.notes[0].text = "No incluir"
    let p = Project(name: "Nombre de proyecto privado", cuts: [cut, cut], active: 1)
    let handoff = Handoff(request: "", launch: false, fullProject: false)
    let dir = try await handoff.write(
      project: p, time: 1.75, notes: cut.notes, root: root, token: id)
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: dir.appendingPathComponent("Project.reel").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Media").path))
    let raw = try Data(contentsOf: dir.appendingPathComponent("Context.json"))
    let info = try JSONDecoder().decode(Handoff.Context.self, from: raw)
    XCTAssertEqual(info.cutsAtSeconds, [0, 3])
    XCTAssertEqual(info.version, 2)
    XCTAssertEqual(info.playheadSeconds, 1.75)
    XCTAssertTrue(info.notes.isEmpty)
    XCTAssertTrue(info.frames.values.contains(1.75))
    XCTAssertLessThanOrEqual(info.frames.count, 6)
    for name in info.frames.keys {
      let image = try Data(contentsOf: dir.appendingPathComponent(name))
      XCTAssertEqual(Array(image.prefix(2)), [255, 216])
    }
    let text = String(decoding: raw, as: UTF8.self)
    for secret in [p.name, "No incluir", "file:", "/Users/", "v1.mp4"] {
      XCTAssertFalse(text.contains(secret))
    }
    let movie = try await MediaItem.read(dir.appendingPathComponent("Edit.mp4"))
    XCTAssertTrue(movie.video)
    XCTAssertEqual(movie.length, 6, accuracy: 0.1)
    let shortcut = dir.appendingPathComponent("Return.reelback")
    XCTAssertThrowsError(try Handoff.project(for: shortcut, defaults: defaults))
    let source = root.appendingPathComponent("Original.reel")
    try JSONEncoder().encode(p).write(to: source)
    defaults.set(source.path, forKey: "reelReturn:" + id.uuidString)
    XCTAssertEqual(try Handoff.project(for: shortcut, defaults: defaults).path, source.path)
    try source.path.write(to: shortcut, atomically: true, encoding: .utf8)
    XCTAssertThrowsError(try Handoff.project(for: shortcut, defaults: defaults))
  }

  func testRelinkPreservesVersionsAndTrackEdits() async throws {
    let missing = URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mp4")
    var cut = ReelTests.fixture
    let file = cut.clips[0].url
    cut.layers = [LayerTrack(url: file, video: true, at: 1, sourceIn: 0.1, span: 1)]
    var next = cut
    next.id = UUID()
    next.parent = cut.id
    next.layers[0].muted = true
    let project = Project(name: "Prueba", cuts: [cut, next], active: 1, library: [file])
    let moved = project.replacingMedia([file: missing])
    XCTAssertEqual(moved.missingMedia(in: moved.files), [missing])
    try await moved.validateMedia(file, replacing: missing)
    let updated = moved.replacingMedia([missing: file])
    XCTAssertEqual(updated.cuts, project.cuts)
    XCTAssertEqual(updated.library, project.library)
    XCTAssertEqual(updated.active, 1)
    XCTAssertEqual(updated.parentIndex(of: 1), 0)
    XCTAssertEqual(moved.cut.clips[0].url, missing)
    try updated.validate()
    _ = try await Movie.assemble(updated.cut)
    var longer = moved
    longer.cuts[0].clips[0].length = 998
    do {
      try await longer.validateMedia(file, replacing: missing)
      XCTFail("Accepted truncated source")
    } catch is Problem {}
    var music = moved
    music.cuts[1].music = missing
    XCTAssertEqual(music.replacingMedia([missing: file]).cuts[1].music, file)
  }

  func testFolderNamesAreUniqueAndLocal() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    var p = Project(name: "Marea baja", cuts: [ReelTests.fixture])
    XCTAssertEqual(
      try Handoff.makeFolder(named: p.name + " · V1", root: root).lastPathComponent,
      "Marea baja · V1")
    XCTAssertEqual(
      try Handoff.makeFolder(named: p.name + " · V1", root: root).lastPathComponent,
      "Marea baja · V1 (2)")
    p.name = "../../Prueba/a:b"
    XCTAssertEqual(
      try Handoff.makeFolder(named: p.name + " · V1", root: root).deletingLastPathComponent().path,
      root.path)
  }

  @MainActor func testReturnPreviewDiscardApplyUndo() async throws {
    let s = Studio(restore: false)
    let cut = ReelTests.fixture
    let from = cut.clips[0].url
    s.project = Project(name: "Vuelta", cuts: [cut])
    s.setMovie(try await Movie.assemble(cut), cut: cut)
    s.command = "Mi borrador"
    try await s.reviewReturn(from)
    let discarded = try XCTUnwrap(s.proposal?.clips.first?.url)
    XCTAssertNotEqual(discarded, from)
    XCTAssertEqual(s.project?.cuts.count, 1)
    s.compare(true, discard: true)
    await s.operation?.value
    XCTAssertFalse(FileManager.default.fileExists(atPath: discarded.path))
    XCTAssertEqual(s.cut, cut)
    try await s.reviewReturn(from)
    let retained = try XCTUnwrap(s.proposal?.clips.first?.url)
    defer { try? FileManager.default.removeItem(at: retained) }
    s.apply()
    XCTAssertEqual(s.project?.cuts.count, 2)
    XCTAssertEqual(s.cut.clips.first?.url, retained)
    XCTAssertEqual(s.command, "Mi borrador")
    s.undo()
    await s.operation?.value
    XCTAssertEqual(s.cut, cut)
    XCTAssertTrue(FileManager.default.fileExists(atPath: from.path))
  }
}
