import XCTest

@testable import Reel

private final class StreamFixture: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Type": "text/event-stream"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    func send(_ line: String) {
      client?.urlProtocol(self, didLoad: Data(("data: " + line + "\r\n\r\n").utf8))
    }
    send(#"{"type":"response.in_progress"}"#)
    send(#"{"type":"response.output_text.delta","delta":"{\"reply\":\"Voy a silenciar"}"#)
    if request.value(forHTTPHeaderField: "Authorization") == "Bearer pause" { return }
    if request.value(forHTTPHeaderField: "Authorization") == "Bearer two-notes" {
      send(
        #"{"type":"response.output_text.delta","delta":" el plano\",\"actions\":[{\"kind\":\"mute\",\"a\":0,\"b\":0,\"target\":4,\"note\":2},{\"kind\":\"mute\",\"a\":0,\"b\":0,\"target\":1,\"note\":3}]}"}"#
      )
    } else {
      send(
        #"{"type":"response.output_text.delta","delta":" el plano\",\"actions\":[{\"kind\":\"mute\",\"a\":0,\"b\":0,\"target\":4,\"note\":2}]}"}"#
      )
    }
    if request.value(forHTTPHeaderField: "Authorization") != "Bearer truncated" {
      send(#"{"type":"response.completed","response":{"status":"completed"}}"#)
    }
    client?.urlProtocolDidFinishLoading(self)
  }
}

final class ActivityTests: XCTestCase {
  func testPartialReply() throws {
    var stream = ResponseStream()
    func feed(_ chunk: String) throws {
      let data = try JSONSerialization.data(withJSONObject: [
        "type": "response.output_text.delta", "delta": chunk,
      ])
      XCTAssertNil(try stream.feed("data: " + String(decoding: data, as: UTF8.self)))
      XCTAssertNil(try stream.feed(""))
    }
    try feed(" { \"rep")
    XCTAssertEqual(stream.reply, "")
    try feed("ly\" : \"Mira ")
    XCTAssertEqual(stream.reply, "Mira ")
    try feed("\\")
    XCTAssertEqual(stream.reply, "Mira ")
    try feed("\"esto\\\"\\n")
    XCTAssertEqual(stream.reply, "Mira \"esto\"\n")
    try feed("\\uD83D")
    XCTAssertEqual(stream.reply, "Mira \"esto\"\n")
    try feed("\\uDE00")
    XCTAssertEqual(stream.reply, "Mira \"esto\"\n😀")
    try feed("\",\"actions\":[],\"object3D\":[")
    try feed("{\"shape\":\"sphere\"}")
    XCTAssertEqual(stream.reply, "Mira \"esto\"\n😀")
    XCTAssertEqual(stream.phase, .planning)
  }

  @MainActor private func start(_ mode: String) async throws -> Studio {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StreamFixture.self]
    config.timeoutIntervalForRequest = 4
    let s = Studio(restore: false)
    let cut = ReelTests.fixture
    s.project = Project(name: "Test", cuts: [cut])
    s.movie = try await Movie.assemble(cut)
    if mode == "plan" {
      let model = PlanModel(slug: PlanModel.astra, display_name: "Astra", visibility: "list")
      s.account = PlanAccount(
        client: "test", subject: "test", email: nil,
        tokens: .init(access: mode, refresh: nil, idToken: "", scope: "", expiry: .distantFuture),
        models: [model], selection: model.slug)
    } else {
      s.key = mode
    }
    s.excludedNotes = [cut.notes[0].id]
    if mode != "complete" { s.command = "Silencia el plano de la nota" }
    s.submit(session: URLSession(configuration: config))
    return s
  }
  @MainActor func testNotesAloneAndDiscard() async throws {
    let s = try await start("complete")
    await s.operation?.value
    let job = try XCTUnwrap(s.activity.first)
    XCTAssertEqual(job.notes, [s.cut.notes[1]])
    XCTAssertFalse(job.prompt.isEmpty)
    XCTAssertEqual(job.reply, "Voy a silenciar el plano")
    XCTAssertEqual(
      job.steps,
      [
        .preparing, .requesting, .generating, .writing, .planning, .checking, .previewing,
        .proposed,
      ])
    XCTAssertTrue(s.proposal?.clips.last?.muted == true)
    XCTAssertTrue(s.project?.cut.clips.last?.muted == false)
    s.compare(true, discard: true)
    await s.operation?.value
    XCTAssertEqual(s.activity.first?.phase, .discarded)
    XCTAssertNil(s.proposal)
  }
  @MainActor func testStopDuringModelResponse() async throws {
    let s = try await start("pause")
    for _ in 0..<150 {
      if s.activity.first?.reply == "Voy a silenciar" { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertTrue(s.working)
    XCTAssertEqual(s.activity.first?.reply, "Voy a silenciar")
    XCTAssertNil(s.proposal)
    s.operation?.cancel()
    await s.operation?.value
    XCTAssertEqual(s.activity.first?.phase, .cancelled)
    XCTAssertFalse(s.busy)
    XCTAssertNil(s.proposal)
    XCTAssertEqual(s.command, "Silencia el plano de la nota")
    XCTAssertEqual(s.selectedNotes, [s.cut.notes[1]])
    XCTAssertTrue(s.history.isEmpty)
  }
  @MainActor func testPlanStreamAndSessionHistory() async throws {
    let s = try await start("plan")
    await s.operation?.value
    let request = try XCTUnwrap(s.activity.first)
    XCTAssertEqual(request.model, "Astra")
    XCTAssertEqual(request.prompt, "Silencia el plano de la nota")
    XCTAssertEqual(request.notes, [s.cut.notes[1]])
    XCTAssertTrue(request.steps.contains(.writing))
    XCTAssertEqual(request.phase, .proposed)
    XCTAssertEqual(s.history, [request.prompt, request.reply])
    XCTAssertTrue(s.command.isEmpty)
    s.compare(true, discard: true)
    await s.operation?.value
    s.home()
    XCTAssertTrue(s.activity.isEmpty)
    XCTAssertTrue(s.history.isEmpty)
  }

  func testCompletionOverridesPartialTextAndIgnoresOtherEvents() throws {
    var stream = ResponseStream()
    _ = try stream.feed(#"data: {"type":"response.reasoning_summary_text.delta","delta":"other"}"#)
    XCTAssertNil(try stream.feed(""))
    XCTAssertEqual(stream.reply, "")
    _ = try stream.feed(
      #"data: {"type":"response.output_text.delta","delta":"{\"reply\":\"Provisional"}"#)
    XCTAssertNil(try stream.feed(""))
    XCTAssertEqual(stream.reply, "Provisional")
    _ = try stream.feed(
      #"data: {"type":"response.completed","response":{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"{\"reply\":\"Final\",\"actions\":[]}"}]}]}}"#
    )
    XCTAssertEqual(try stream.feed("")?.reply, "Final")
  }

  @MainActor func testInterruptedStreamCannotEdit() async throws {
    let s = try await start("truncated")
    await s.operation?.value
    XCTAssertEqual(s.activity.first?.phase, .failed)
    XCTAssertNil(s.proposal)
    XCTAssertFalse(s.command.isEmpty)
    XCTAssertTrue(s.history.isEmpty)
  }
}

extension ActivityTests {
  @MainActor func testFrameNoteSaveAndSend() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StreamFixture.self]
    let session = URLSession(configuration: config)
    let s = Studio(restore: false)
    let cut = ReelTests.fixture
    let original = cut.notes[1]
    s.key = "two-notes"
    s.movie = try await Movie.assemble(cut)
    s.project = Project(name: "Notes", cuts: [cut])
    s.excludedNotes = [cut.notes[0].id, original.id]
    s.annotate(edit: original)
    s.draft?.text = "  Look here  "
    s.storeNote()
    XCTAssertTrue(s.activity.isEmpty)
    XCTAssertNil(s.draft)
    XCTAssertEqual(s.selectedNotes.map(\.text), ["Look here"])
    XCTAssertEqual(s.selectedNotes.first?.id, original.id)
    s.annotate(CGRect(x: 0.1, y: 0.3, width: 0.25, height: 0.4))
    s.draft?.text = " \n"
    s.sendNote(session: session)
    XCTAssertNotNil(s.draft)
    XCTAssertTrue(s.activity.isEmpty)
    s.draft?.text = "Mute this"
    let note = try XCTUnwrap(s.draft)
    s.sendNote(session: session)
    XCTAssertNil(s.draft)
    XCTAssertEqual(s.activity.first?.notes, [s.cut.notes[1], note])
    XCTAssertEqual(s.cut.notes.count, 3)
    await s.operation?.value
    XCTAssertEqual(s.activity.first?.phase, .proposed, s.activity.first?.error ?? "")
  }

  func testNoteStaysInViewerAtEdgesAndZoom() {
    let viewer = CGSize(width: 720, height: 460)
    for x in [0.0, 0.45, 0.9] {
      for y in [0.0, 0.45, 0.9] {
        for zoom in [1.0, 1.5, 3.0] {
          let rect = CGRect(x: x, y: y, width: 0.1, height: 0.1)
          let panel = FrameNoteLayout(
            rect: rect, video: CGSize(width: 720, height: 405), viewer: viewer, zoom: zoom)
          XCTAssertTrue(CGRect(origin: .zero, size: viewer).contains(panel.frame))
        }
      }
    }
  }
}
