import AVFoundation
import XCTest

@testable import Reel

// Exercise the streamed contract without touching the keychain or the network.
private final class VisualFixture: URLProtocol {
  static let lock = NSLock()
  static var responses = [Suggestion]()
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    Self.lock.lock()
    let item = Self.responses.isEmpty ? nil : Self.responses.removeFirst()
    Self.lock.unlock()
    guard let item, let msg = try? JSONEncoder().encode(item) else {
      client?.urlProtocol(self, didFailWithError: Problem("Unexpected model call"))
      return
    }
    let body: [String: Any] = [
      "type": "response.completed",
      "response": [
        "status": "completed",
        "output": [
          [
            "type": "message",
            "content": [["type": "output_text", "text": String(decoding: msg, as: UTF8.self)]],
          ]
        ],
      ],
    ]
    let event = try! JSONSerialization.data(withJSONObject: body)
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Type": "text/event-stream"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data("data: ".utf8) + event + Data("\n\n".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
final class VisualTests: XCTestCase {
  @MainActor private func runRequest(_ replies: [Suggestion], prompt: String) async throws -> Studio
  {
    let c = ReelTests.fixture
    let s = Studio(restore: false)
    s.project = Project(name: "Auto", cuts: [c])
    s.movie = try await Movie.assemble(c)
    s.excludedNotes = Set(c.notes.map(\.id))
    s.key = "mock"
    s.command = prompt
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [VisualFixture.self]
    VisualFixture.responses = replies
    s.submit(session: URLSession(configuration: config))
    await s.operation?.value
    s.pause()
    return s
  }
  @MainActor func testTimedCutUsesOneRequestWithoutImages() async throws {
    let s = try await runRequest(
      [Suggestion(reply: "Corte", actions: [Action(.remove, 4, 6)])],
      prompt: "Quita los últimos dos segundos")
    XCTAssertEqual(s.proposal?.duration, 4)
    let job = try XCTUnwrap(s.activity.first)
    XCTAssertEqual(job.steps.filter { $0 == .requesting }.count, 1)
    XCTAssertTrue(job.inspectedTimes.isEmpty)
    XCTAssertFalse(job.steps.contains(.inspecting))
    let c = ReelTests.fixture
    let movie = try await Movie.assemble(c)
    let req = try await Assistant.makeRequest(
      connection: AIConnection(token: "fake", model: "test", plan: true), prompt: job.prompt,
      cut: c, notes: [], at: 0, movie: movie, frames: false, history: [])
    let payload = String(decoding: try XCTUnwrap(req.httpBody), as: UTF8.self)
    XCTAssertFalse(payload.contains("input_image"))
    XCTAssertTrue(payload.contains("inspect"))
  }
  @MainActor func testModelRequestsOnlySelectedTimesAndContinues() async throws {
    let s = try await runRequest(
      [
        Suggestion(reply: "Reviso dos momentos", actions: [], inspect: [3, 0.5, 0.5]),
        Suggestion(reply: "Resultado", actions: []),
      ], prompt: "¿Qué cambia en este plano?")
    let job = try XCTUnwrap(s.activity.first)
    XCTAssertEqual(job.inspectedTimes, [0.5, 3])
    XCTAssertEqual(job.steps.filter { $0 == .requesting }.count, 2)
    XCTAssertEqual(job.phase, .answered)
    XCTAssertEqual(s.history, [job.prompt, "Resultado"])
    XCTAssertNil(s.proposal)
  }
  @MainActor func testInvalidInspectionDoesNotChangeProject() async throws {
    let inspect = Suggestion(reply: "Miro", actions: [], inspect: [1])
    for replies in [
      [Suggestion(reply: "Fuera", actions: [], inspect: [7])],
      [Suggestion(reply: "Demasiadas", actions: [], inspect: Array(repeating: 1.0, count: 13))],
      [Suggestion(reply: "Mezcla", actions: [Action(.mute)], inspect: [1])], [inspect, inspect],
    ] {
      let s = try await runRequest(replies, prompt: "Mira el plano")
      XCTAssertEqual(s.activity.first?.phase, .failed)
      XCTAssertEqual(s.command, "Mira el plano")
      XCTAssertEqual(s.cut.duration, 6)
      XCTAssertFalse(s.cut.clips.contains(where: \.muted))
      XCTAssertEqual(s.project?.cuts.count, 1)
      XCTAssertNil(s.proposal)
    }
  }
  @MainActor func testInspectReviseAndDiscard() async throws {
    let c = ReelTests.fixture
    let s = Studio(restore: false)
    s.project = Project(name: "Review", cuts: [c])
    s.movie = try await Movie.assemble(c)
    s.key = "mock"
    s.command = "Crea una animación"
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [VisualFixture.self]
    var art = Artwork(
      title: "A", start: 0, end: 0.6, code: "ellipse(W/2,H/2,10,10,'#ffffff');", notes: [1, 2])
    var revised = art
    revised.code = "path([0,0,W,H],'#ffffff',3);"
    revised.title = "B"
    VisualFixture.responses = [
      Suggestion(reply: "Inspect", actions: [], inspect: [1.1, 1.3]),
      Suggestion(reply: "Draft", actions: [], artwork: art),
      Suggestion(reply: "Adjust", actions: [], artwork: revised, approved: false),
      Suggestion(reply: "OK", actions: [], approved: true),
    ]
    s.submit(session: URLSession(configuration: config))
    await s.operation?.value
    s.pause()
    let layer = try XCTUnwrap(s.proposal?.layers.first, s.answer)
    XCTAssertEqual(s.project?.cut, c)
    XCTAssertEqual(layer.artwork?.title, "B")
    XCTAssertEqual(layer.artwork?.approved, true)
    XCTAssertEqual(layer.artwork?.review, "OK")
    XCTAssertTrue(
      layer.artwork?.sampled?.contains(where: { abs($0 - 1.1) <= 0.5 / s.rate }) == true)
    XCTAssertEqual(s.activity.first?.steps.filter { $0 == .reviewing }.count, 2)
    XCTAssertTrue(VisualFixture.responses.isEmpty)
    XCTAssertTrue(FileManager.default.fileExists(atPath: layer.url.path))
    s.compare(true, discard: true)
    await s.operation?.value
    XCTAssertFalse(FileManager.default.fileExists(atPath: layer.url.path))
    XCTAssertEqual(s.cut, c)
    art.notes = [1]
    XCTAssertThrowsError(
      try Suggestion(reply: "Partial", actions: [], artwork: art).validateCoverage(
        cut: c, notes: c.notes, notesOnly: true))
  }
  @MainActor func testDraftApprovalRendersFullSizeWithoutAnotherRequest() async throws {
    let old = UserDefaults.standard.object(forKey: "reelFastPreview")
    defer { UserDefaults.standard.set(old, forKey: "reelFastPreview") }
    UserDefaults.standard.set(true, forKey: "reelFastPreview")
    let art = Artwork(title: "Mark", start: 0, end: 0.25, code: "ellipse(240,135,32,32,'#ffffff');")
    let s = try await runRequest(
      [
        Suggestion(reply: "Inspect", actions: [], inspect: [0]),
        Suggestion(reply: "Draw", actions: [], artwork: art),
        Suggestion(reply: "OK", actions: [], approved: true),
      ], prompt: "Add a dot")
    let draft = try XCTUnwrap(s.proposal?.layers.first?.url, s.answer)
    XCTAssertTrue(s.needsFinalRender)
    let lo = try await Movie.assemble(Cut(clips: [Clip(url: draft, length: 0.25)]))
    XCTAssertEqual(lo.sourceSize.width, 480)
    s.compare(true)
    await s.operation?.value
    s.apply()
    XCTAssertEqual(s.project?.cuts.count, 1)
    s.compare(false)
    await s.operation?.value
    s.apply()
    await s.operation?.value
    let final = try XCTUnwrap(s.project?.cut.layers.first?.url, s.problem ?? "")
    defer { Drawing.deleteTemp(final) }
    XCTAssertFalse(s.needsFinalRender)
    XCTAssertFalse(FileManager.default.fileExists(atPath: draft.path))
    XCTAssertNotEqual(final, draft)
    let hi = try await Movie.assemble(Cut(clips: [Clip(url: final, length: 0.25)]))
    XCTAssertEqual(hi.sourceSize.width, 960)
    XCTAssertEqual(s.project?.cuts.count, 2)
    XCTAssertTrue(VisualFixture.responses.isEmpty)
  }

  func testNoHostAPIs() async throws {
    let art = Artwork(
      title: "Boundary", start: 0, end: 1,
      code:
        "if(typeof fetch!=='undefined'||typeof require!=='undefined'||typeof process!=='undefined'||typeof ObjC!=='undefined') throw Error('host'); ellipse(1,1,1,1,'#ffffff');"
    )
    let marks = try await Drawing.compute(
      art, size: CGSize(width: 50, height: 50), fps: 1, count: 1)
    XCTAssertEqual(marks.first?.count, 1)
  }
}
