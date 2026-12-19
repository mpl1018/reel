import Foundation
import XCTest

@testable import Reel

final class AgentTests: XCTestCase {
  private func temp() throws -> URL {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Reel test " + UUID().uuidString)
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
    addTeardownBlock { try? FileManager.default.removeItem(at: path) }
    return path
  }

  private func cli(_ script: String) throws -> URL {
    let file = try temp().appendingPathComponent("codex")
    try ("#!/bin/sh\nset -eu\n" + script).write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    return file
  }

  func testRunnerScopeAndProgress() {
    let args = CodexRunner.arguments(
      folder: URL(fileURLWithPath: "/tmp/Workspace A"), model: PlanModel.astra,
      images: ["Frame-1.jpg"])
    XCTAssertTrue(args.contains("workspace-write"))
    XCTAssertTrue(args.contains("--ignore-user-config"))
    XCTAssertTrue(args.contains("--ephemeral"))
    XCTAssertTrue(args.contains("sandbox_workspace_write.network_access=false"))
    XCTAssertFalse(args.contains("danger-full-access"))
    XCTAssertFalse(args.contains("--add-dir"))
    XCTAssertEqual(args.last, "-")
    XCTAssertEqual(
      CodexRunner.status(
        Data(
          #"{"type":"item.started","item":{"type":"command_execution","command":"blender -b foo.blend"}}"#
            .utf8)), "Working in Blender…")
    XCTAssertNil(CodexRunner.status(Data("bad event".utf8)))
  }

  func testSourcesAreExplicitAndPrivate() throws {
    let root = try temp()
    let source = root.appendingPathComponent("originals")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
    let model = source.appendingPathComponent("ship.blend")
    try Data("source".utf8).write(to: model)
    try Data("secret".utf8).write(to: source.appendingPathComponent(".env"))
    try Data("ignored".utf8).write(to: source.appendingPathComponent("key.pem"))
    let link = AgentSources(source: source)
    let file = root.appendingPathComponent("test.reel")
    let p = Project(name: "A", cuts: [ReelTests.fixture])
    try link.store(file, p)
    defer { try? FileManager.default.removeItem(at: AgentSources.record(file, p)) }
    XCTAssertEqual(AgentSources.load(file, p), link)
    XCTAssertNil(AgentSources.load(root.appendingPathComponent("other.reel"), p))
    XCTAssertNil(AgentSources.load(file, Project(name: "B", cuts: [ReelTests.fixture])))
    let stage = try temp()
    try link.stage(in: stage)
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(
        atPath: stage.appendingPathComponent("Sources").path), ["ship.blend"])
    try Data("edited".utf8).write(to: stage.appendingPathComponent("Sources/ship.blend"))
    XCTAssertEqual(try Data(contentsOf: model), Data("source".utf8))
    try FileManager.default.createSymbolicLink(
      at: source.appendingPathComponent("alias.blend"), withDestinationURL: model)
    XCTAssertThrowsError(try link.stage(in: temp()))
  }

  @MainActor func testSendThroughCLIAndReeditScene() async throws {
    let c = ReelTests.fixture
    let s = Studio(restore: false)
    s.project = Project(name: "Agent", cuts: [c])
    s.setMovie(try await Movie.assemble(c), cut: c)
    s.useAgent = true
    let model = try temp().appendingPathComponent("Robot.blend")
    try Data("original".utf8).write(to: model)
    s.agentSources = AgentSources(source: model)
    s.excludedNotes = [c.notes[1].id]
    s.command = "move the wing; exit 1"
    s.agentExecutable = try cli(
      """
      test -s Frame-1.jpg && test -s Sources/Robot.blend
      test "$(cat Sources/Robot.blend)" = original
      grep -q 'move the wing; exit 1'
      ! grep -q '\(c.notes[1].id.uuidString)' Project.reel || exit 6
      test -z "${OPENAI_API_KEY:-}"
      echo '{"type":"item.started","item":{"type":"command_execution","command":"blender -b"}}'
      cp Media/*v2.mp4 Patch.mp4
      echo updated > Updated.blend
      echo '{"cutID":"\(c.id.uuidString)","tracks":[{"file":"Patch.mp4","at":0.25,"span":1,"scene":"Updated.blend"}]}' > Tracks.json
      echo "Moved it." > Reply.txt
      """)
    s.submit()
    await s.operation?.value
    XCTAssertEqual(s.answer, "Moved it.")
    XCTAssertEqual(s.activity.first?.phase, .proposed)
    XCTAssertEqual(s.project?.cut, c)
    let patch = try XCTUnwrap(s.proposal?.layers.last)
    defer { try? FileManager.default.removeItem(at: patch.url.deletingLastPathComponent()) }
    XCTAssertEqual(patch.linkedScene, true)
    XCTAssertEqual(patch.at, 0.25)
    XCTAssertEqual(patch.span, 1)
    XCTAssertEqual(try Data(contentsOf: model), Data("original".utf8))
    s.apply()
    XCTAssertEqual(s.project?.cuts.count, 2)
    XCTAssertEqual(s.cut.handledNotes, [c.notes[0].id])
    let job = AgentEdit(
      project: try XCTUnwrap(s.project), movie: try XCTUnwrap(s.movie), time: 0.5, notes: [],
      references: [], sources: nil, question: "Again", history: [], model: PlanModel.astra)
    let folder = try temp()
    _ = try await job.prepare(in: folder)
    let files = try FileManager.default.contentsOfDirectory(
      atPath: folder.appendingPathComponent("Media").path)
    XCTAssertTrue(files.contains { $0.hasSuffix("Patch.blend") })
    s.undo()
    await s.operation?.value
    XCTAssertEqual(s.cut, c)
  }

  @MainActor func testFailureAndStopPreserveDraft() async throws {
    let c = ReelTests.fixture
    let s = Studio(restore: false)
    s.project = Project(name: "Agent", cuts: [c])
    s.setMovie(try await Movie.assemble(c), cut: c)
    s.useAgent = true
    s.command = "edit the scene"
    s.agentExecutable = try cli("echo 'no login' >&2; exit 1")
    s.submit()
    await s.operation?.value
    XCTAssertEqual(s.activity.first?.phase, .failed)
    XCTAssertTrue(s.answer.contains("no login"))
    XCTAssertEqual(s.command, "edit the scene")
    s.agentExecutable = try cli("exec /bin/sleep 15")
    s.submit()
    for _ in 0..<90 {
      if s.activity.first?.phase == .agent { break }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    try await Task.sleep(nanoseconds: 200_000_000)
    s.operation?.cancel()
    await s.operation?.value
    XCTAssertEqual(s.activity.first?.phase, .cancelled)
    XCTAssertEqual(s.command, "edit the scene")
    XCTAssertEqual(s.cut, c)
    XCTAssertNil(s.proposal)
  }
  func testRendererRejectsUnlinkedScenesAndUnsafeRequestIDs() async throws {
    let job = try temp()
    let sources = job.appendingPathComponent("Sources")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: false)
    let renderer = try AgentBlender(job: job, scratch: temp().appendingPathComponent("private"))
    // Files created by an agent after staging cannot be opened in native Blender.
    try Data("untrusted".utf8).write(to: sources.appendingPathComponent("other.blend"))
    for id in ["../other", "valid"] {
      let request = ["id": id, "scene": "Sources/other.blend"]
      try JSONEncoder().encode(request).write(
        to: job.appendingPathComponent("BlenderRequest.json"), options: .atomic)
      try await renderer.poll(report: { _ in })
    }
    let error = try JSONDecoder().decode(
      [String: String].self,
      from: Data(contentsOf: job.appendingPathComponent("Blender-valid/result.json")))
    XCTAssertTrue(error["error"]?.contains("linked") == true)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: job.path).count, 3)
  }

  func testNativeBlenderReadsSnapshotAfterJobFileChanges() async throws {
    guard
      FileManager.default.isExecutableFile(
        atPath: "/Applications/Blender.app/Contents/MacOS/Blender")
    else {
      throw XCTSkip("Blender not installed")
    }
    let job = try temp()
    let copy = job.appendingPathComponent("Sources/test.blend")
    try FileManager.default.createDirectory(
      at: copy.deletingLastPathComponent(), withIntermediateDirectories: false)
    try FileManager.default.copyItem(
      at: ReelTests.source.appendingPathComponent("v1.blend"), to: copy)
    let renderer = try AgentBlender(job: job, scratch: temp().appendingPathComponent("private"))
    try Data("changed".utf8).write(to: copy)
    let request = ["id": "check", "scene": "Sources/test.blend"]
    try JSONEncoder().encode(request).write(to: job.appendingPathComponent("BlenderRequest.json"))
    try await renderer.poll(report: { _ in })
    let data = try Data(contentsOf: job.appendingPathComponent("Blender-check/result.json"))
    let info = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertNil(info["error"])
    XCTAssertNotNil(info["objects"])
  }
  @MainActor func testSharedChatRoundTripAndIsolation() async throws {
    let root = try temp()
    let file = root.appendingPathComponent("Video.reel")
    let c = ReelTests.fixture
    let p = Project(name: "Movie", cuts: [c])
    try JSONEncoder().encode(p).write(to: file)
    let w = try await SharedWorkspace.prepare(p, file: file, root: root)
    w.connect(to: file, project: p)
    defer {
      w.resetChat()
      SharedWorkspace.disconnect(file, project: p)
    }
    let thread = UUID().uuidString.lowercased()
    XCTAssertTrue(try w.desktopLink().absoluteString.hasPrefix("codex://threads/new?"))
    let cli = try cli(
      """
      case "$*" in *--ephemeral*) exit 12;; esac
      test -s Project.reel
      test -d Inbox && test -d Sources
      reply=""
      while test "$#" -gt 0; do
        if test "$1" = "--output-last-message"; then reply="$2"; fi
        if test "$1" = "resume"; then test "$2" = "\(thread)"; test -f Sources/demo.svg; echo resumed > "$reply"; fi
        shift
      done
      dir=$(dirname "$reply")
      test -s "$dir/Context.json" && test -s "$dir/Edit.md"
      cat >/dev/null
      if ! test -s "$reply"; then echo first > "$reply"; echo original > Sources/demo.svg; fi
      echo '{"type":"thread.started","thread_id":"\(thread)"}'
      """)
    for expected in ["first", "resumed"] {
      let s = Studio(restore: false)
      s.agentExecutable = cli
      s.open(file)
      await s.operation?.value
      s.useAgent = true
      s.command = "hello"
      s.submit()
      await s.operation?.value
      XCTAssertEqual(s.answer, expected)
      XCTAssertEqual(w.thread, thread)
      XCTAssertEqual(try w.desktopLink().absoluteString, "codex://threads/" + thread)
    }
    XCTAssertThrowsError(try w.rememberThread(UUID().uuidString))
    XCTAssertThrowsError(try w.rememberThread("invalid"))
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: w.sessions.path).count, 2)
    w.resetChat()
    XCTAssertNil(w.thread)
  }

  @MainActor func testInboxReviewsOnceAndOnlyOnCorrectCut() async throws {
    let root = try temp()
    let file = root.appendingPathComponent("Video.reel")
    let c = ReelTests.fixture
    let p = Project(name: "Movie", cuts: [c])
    let w = try await SharedWorkspace.prepare(p, file: file, root: root)
    w.connect(to: file, project: p)
    defer {
      SharedWorkspace.disconnect(file, project: p)
      UserDefaults.standard.removeObject(forKey: "reelInbox:" + w.folder.path)
    }
    try await w.prepareChat(legacy: nil)
    let s = Studio(restore: false)
    s.project = p
    s.url = file
    s.setMovie(try await Movie.assemble(c), cut: c)
    let manifest = w.inbox.appendingPathComponent("Tracks.json")
    let fm = FileManager.default
    try fm.copyItem(at: c.clips[0].url, to: w.inbox.appendingPathComponent("clip.mp4"))
    func deliver(_ id: UUID) throws {
      let result = Handoff.TrackList(
        cutID: id, tracks: [.init(file: "clip.mp4", at: 0.25, span: 1)])
      try JSONEncoder().encode(result).write(to: manifest, options: .atomic)
      try fm.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -5)], ofItemAtPath: manifest.path)
    }
    try deliver(UUID())
    s.checkInbox()
    XCTAssertNil(s.operation)
    try deliver(c.id)
    s.command = "in progress"
    s.checkInbox()
    XCTAssertNil(s.operation)
    s.command = ""
    s.checkInbox()
    await s.operation?.value
    XCTAssertEqual(s.proposal?.layers.last?.at, 0.25)
    XCTAssertEqual(s.project?.cut, c)
    XCTAssertNil(w.incoming())
    s.compare(true, discard: true)
    await s.operation?.value
    XCTAssertNil(s.proposal)
    s.checkInbox()
    XCTAssertNil(s.operation)
  }

  func testProjectFilesRetainWorkingChangesAcrossSaves() async throws {
    let root = try temp()
    let p = Project(name: "Movie", cuts: [ReelTests.fixture])
    let file = root.appendingPathComponent("test.reel")
    let w = try await SharedWorkspace.prepare(p, file: file, root: root)
    let legacy = root.appendingPathComponent("Ship.blend")
    try Data("source".utf8).write(to: legacy)
    try await w.prepareChat(legacy: .init(source: legacy))
    let copy = w.sources.appendingPathComponent("Ship.blend")
    try Data("changed".utf8).write(to: copy)
    let sound = root.appendingPathComponent("Score.logicx")
    let title = root.appendingPathComponent("Titel.srt")
    for url in [sound, title] { try Data("file".utf8).write(to: url) }
    try await w.addFiles([sound, title])
    try await w.prepareChat(legacy: .init(source: legacy))
    try await w.refresh(p)
    XCTAssertEqual(try Data(contentsOf: copy), Data("changed".utf8))
    XCTAssertEqual(try Data(contentsOf: legacy), Data("source".utf8))
    for url in [sound, title] {
      XCTAssertTrue(
        FileManager.default.fileExists(
          atPath: w.sources.appendingPathComponent(url.lastPathComponent).path))
    }
    let external = try temp()
    try FileManager.default.removeItem(at: w.sources)
    try FileManager.default.createSymbolicLink(at: w.sources, withDestinationURL: external)
    do {
      try await w.addFiles([sound])
      XCTFail("Followed a symlink")
    } catch {}
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: external.path).isEmpty)
  }

  func testDesktopLookupRequiresAnExactWorkspaceMatch() async throws {
    let w = SharedWorkspace(folder: try temp())
    defer { w.resetChat() }
    let id = UUID().uuidString.lowercased()
    let script = try cli(
      """
      read -r line
      echo '{"id":1,"result":{}}'
      read -r line
      read -r line
      echo '{"id":2,"result":{"data":[{"cwd":"/another-project","id":"\(UUID().uuidString)","createdAt":9000000000},{"cwd":"\(w.folder.path)","id":"\(id)","createdAt":9000000000}]}}'
      """)
    w.desktopOpened()
    try await w.findDesktopChat(using: script)
    XCTAssertEqual(w.thread, id)
  }
}
