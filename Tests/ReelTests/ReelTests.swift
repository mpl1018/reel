import AVFoundation
import XCTest

@testable import Reel

final class ReelTests: XCTestCase {
  static let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("demo")
  var cut: Cut { Self.fixture }
  static var fixture: Cut {
    Cut(
      clips: [
        Clip(url: source.appendingPathComponent("v1.mp4"), length: 3),
        Clip(url: source.appendingPathComponent("v2.mp4"), length: 3),
      ],
      notes: [
        Note(at: 0.5, text: "Título"),
        Note(at: 3.5, rect: CGRect(x: 0.4, y: 0.2, width: 0.1, height: 0.3), text: "Tabla"),
      ])
  }
  func testTiming() throws {
    var c = cut
    try c.apply(Action(.speed, 0.5), at: 1)
    XCTAssertEqual(c.duration, 9)
    XCTAssertEqual(c.notes.map(\.at), [1, 6.5])
    try c.apply(Action(.remove, 0, 2), at: 0)
    XCTAssertEqual(c.duration, 7)
    XCTAssertEqual(c.notes.map(\.at), [4.5])
    XCTAssertEqual(c.clips[0].start, 1)
    try c.apply(Action(.reverseOrder), at: 0)
    XCTAssertEqual(c.notes[0].at, 0.5)
    try c.apply(Action(.split, 2), at: 0)
    XCTAssertEqual(c.clips.count, 3)
    XCTAssertEqual(c.duration, 7)
    XCTAssertThrowsError(try c.apply(Action(.remove, 0, 7), at: 0))
  }
  func testProjects() throws {
    let p = Project(name: "Prueba", cuts: [cut])
    let persisted = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
    try persisted.validate()
    XCTAssertEqual(p.cut, persisted.cut)
    XCTAssertThrowsError(try Project(name: "", cuts: []).validate())
  }
  func testAssistantContract() throws {
    let json =
      #"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"{\"reply\":\"Corte\",\"actions\":[{\"kind\":\"keep\",\"a\":2,\"b\":5}]}"}]}]}"#
    let proposal = try Assistant.parse(Data(json.utf8))
    let c = try proposal.result(from: cut, at: 0)
    XCTAssertEqual(c.duration, 3)
    XCTAssertEqual(c.clips.count, 2)
    XCTAssertThrowsError(
      try Assistant.parse(Data(json.replacingOccurrences(of: "keep", with: "shell").utf8)))
    XCTAssertThrowsError(
      try Assistant.parse(Data(json.replacingOccurrences(of: "completed", with: "incomplete").utf8))
    )
    let invalid = Suggestion(reply: "", actions: [Action(.mute), Action(.keep, 0, 9)])
    XCTAssertThrowsError(try invalid.result(from: cut, at: 0))
  }
  func testRealComposition() async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let music = temp.appendingPathComponent("test.wav")
    let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
    buffer.frameLength = 44100
    for i in 0..<44100 { buffer.floatChannelData?[0][i] = 0.1 * sin(Float(i) * 0.1) }
    do {
      let f = try AVAudioFile(forWriting: music, settings: format.settings)
      try f.write(from: buffer)
    }
    let (items, skipped) = try await Movie.scan(cut.clips.map(\.url) + [music])
    let clips = items.filter(\.video).map(\.clip)
    let audio = items.first(where: { !$0.video })?.url
    XCTAssertEqual(clips.count, 2)
    XCTAssertEqual(skipped, [])
    XCTAssertEqual(audio, music)
    var c = Cut(clips: clips, music: audio)
    try c.apply(Action(.speed, 2), at: 0.5)
    try c.apply(Action(.remove, 0, 0.5), at: 0)
    let movie = try await Movie.assemble(c)
    let frame = try await movie.image(at: 0.5, width: 160)
    XCTAssertEqual(frame.width, 160)
    let url = temp.appendingPathComponent("test.mp4")
    try await movie.export(to: url)
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration)
    XCTAssertEqual(duration.seconds, 4, accuracy: 0.05)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    XCTAssertEqual(audioTracks.count, 1)
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let formats = try await videoTracks[0].load(.formatDescriptions)
    XCTAssertEqual(formats[0].mediaSubType.rawValue, kCMVideoCodecType_H264)
    let review = temp.appendingPathComponent("review.html")
    var notes = cut.notes
    notes[0].text = "</script><script>alert(1)</script>"
    try await Review.write(movie: movie, notes: notes, to: review)
    let html = try String(contentsOf: review, encoding: .utf8)
    XCTAssertTrue(html.contains("data:video/mp4;base64,"))
    XCTAssertFalse(html.contains(notes[0].text))
    XCTAssertFalse(html.contains(Self.source.path))
    XCTAssertTrue(html.contains("[[0.4,0.2],[0.1,0.3]]"))
  }
}
