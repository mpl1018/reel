import XCTest

@testable import Reel

final class MotionTests: XCTestCase {
  var splitScene: Cut {
    let source = ReelTests.fixture.clips[0].url
    let parts = [
      Part(shape: .cylinder, center: [0, 0, 0], radii: [1, 1, 1.8], angles: nil, color: "#0088AA")
    ]
    return Cut(
      clips: [
        Clip(url: source, length: 2.5, sceneVersion: 2, parts: parts),
        Clip(url: source, start: 2.5, length: 0.5, speed: 0.25, sceneVersion: 2, parts: parts),
      ],
      notes: [
        Note(at: 2.266770458, text: "Un rayo revienta la botella"),
        Note(at: 4.333333333333335, text: "Sol y un poco más de tiempo"),
      ])
  }

  func testTwoNoteRenderAlignsWithSplitAndSlowMotion() throws {
    let cut = splitScene
    let request = try Assistant.decode(
      #"{"reply":"Rayo y sol","actions":[],"effects":[{"kind":"strike","note":1,"target":0},{"kind":"sun","note":2}],"extend":1.33333}"#
    )
    XCTAssertEqual(SceneRender.source(cut), 2)
    try request.validateCoverage(cut: cut, notes: cut.notes, notesOnly: true)
    let plan = try XCTUnwrap(request.scenePlan(on: cut, notes: cut.notes, playhead: 0))
    XCTAssertEqual(plan.motion.frames.count, 140)
    XCTAssertEqual(Array(plan.motion.frames[59...64]), [60, 61, 61, 61, 61, 62])
    XCTAssertEqual(plan.motion.events.map(\.frame), [54, 104])
    XCTAssertEqual(plan.parts, cut.clips[0].parts)
    XCTAssertThrowsError(try request.scenePlan(on: cut, notes: [cut.notes[1]], playhead: 0))
    let next = plan.result(on: cut, file: cut.clips[0].url)
    XCTAssertEqual(try Motion.timeline(next), plan.motion)
    XCTAssertEqual(cut.duration, 4.5)
    XCTAssertThrowsError(try request.scenePlan(on: next, notes: next.notes, playhead: 0))
    let move = Suggestion(
      reply: "Mueve el sol", actions: [], effects: [EffectChange(kind: .sun, target: 3.5)])
    let moved = try XCTUnwrap(move.scenePlan(on: next, notes: [], playhead: 0))
    XCTAssertEqual(moved.motion.events.map(\.frame), [54, 84])
    XCTAssertEqual(moved.motion.frames.count, 140)
  }

  func testPartialSpeedChangeDoesNotSatisfyTwoNotes() throws {
    let c = splitScene
    let wrong = try Assistant.decode(
      #"{"reply":"Alargo el plano","actions":[{"kind":"speed","a":0.3,"b":0,"note":2}]}"#)
    XCTAssertThrowsError(try wrong.validateCoverage(cut: c, notes: c.notes, notesOnly: true))
    let missing = Suggestion(reply: "No se puede", actions: [], unsupported: "No disponible")
    XCTAssertThrowsError(try missing.validateCoverage(cut: c, notes: c.notes, notesOnly: true))
    let excluded = Suggestion(
      reply: "Sol", actions: [], effects: [EffectChange(kind: .sun, note: 1)])
    XCTAssertThrowsError(
      try excluded.validateCoverage(cut: c, notes: [c.notes[1]], notesOnly: false))
    let bad = Suggestion(
      reply: "x", actions: [], effects: [EffectChange(kind: .sun, note: 2)], extend: 8)
    XCTAssertThrowsError(try bad.scenePlan(on: c, notes: c.notes, playhead: 0))
    XCTAssertNil(SceneRender.source(ReelTests.fixture))
    XCTAssertThrowsError(try excluded.scenePlan(on: ReelTests.fixture, notes: [], playhead: 0))
  }

  func testEffectsFollowTheCorrectTimeAfterSplit() throws {
    let c = splitScene
    let request = Suggestion(
      reply: "Sol", actions: [], effects: [EffectChange(kind: .sun, target: 3.5)])
    let plan = try XCTUnwrap(request.scenePlan(on: c, notes: [], playhead: 0))
    var next = plan.result(on: c, file: c.clips[0].url)
    try next.apply(Action(.split, 2), at: 0)
    try next.apply(Action(.speed, 0.5), at: 2.1)
    XCTAssertEqual(try Motion.timeline(next).events.first?.time, 5)
    try next.apply(Action(.remove, 0, 1), at: 0)
    XCTAssertEqual(try Motion.timeline(next).events.first?.time, 4)
  }

  @MainActor func testAppliedNotesAndBranchSurviveReopen() async throws {
    let s = Studio(restore: false)
    let initial = ReelTests.fixture
    var old = initial
    old.id = UUID()
    old.title = "Otro montaje"
    s.project = Project(name: "Versiones", cuts: [initial, old])
    var request = EditRequest(
      prompt: "Silencia", model: "test", notes: [initial.notes[1]], version: 1)
    request.update(.phase(.proposed))
    s.activity = [request]
    var update = initial
    update.clips[1].muted = true
    s.proposal = update
    s.apply()
    let saved = try JSONEncoder().encode(s.project)
    let reopened = Studio(restore: false)
    reopened.project = try JSONDecoder().decode(Project.self, from: saved)
    XCTAssertEqual(reopened.previousIndex, 0)
    XCTAssertEqual(reopened.project?.cuts.count, 3)
    XCTAssertEqual(reopened.project?.cuts[1], old)
    XCTAssertEqual(s.selectedNotes, [initial.notes[0]])
    reopened.undo()
    await reopened.operation?.value
    XCTAssertEqual(reopened.project?.active, 0)
    XCTAssertEqual(reopened.nextIndex, 2)
    reopened.undo(redo: true)
    await reopened.operation?.value
    XCTAssertEqual(reopened.project?.active, 2)
    XCTAssertEqual(reopened.selectedNotes, [initial.notes[0]])
    XCTAssertTrue(reopened.cut.clips[1].muted)
  }
}
