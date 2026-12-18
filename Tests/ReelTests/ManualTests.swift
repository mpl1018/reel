import AVFoundation
import XCTest

@testable import Reel

final class ManualTests: XCTestCase {
  @MainActor func testDeleteUndoAndEmptyProject() async throws {
    let c = ReelTests.fixture
    let s = Studio(restore: false)
    s.project = Project(name: "Test", cuts: [c])
    s.setMovie(try await Movie.assemble(c), cut: c)
    s.edit(.video(c.clips[0].id), .delete, at: 1.75)
    await s.operation?.value
    XCTAssertEqual(s.cut.clips.count, 1)
    XCTAssertEqual(s.cut.notes.map(\.at), [0.5])
    XCTAssertEqual(s.duration, 3)
    s.selection = .video(s.cut.clips[0].id)
    s.deleteSelection()
    await s.operation?.value
    XCTAssertTrue(s.cut.clips.isEmpty)
    XCTAssertEqual(s.duration, 0)
    XCTAssertNil(s.player.currentItem)
    try XCTUnwrap(s.project).validate()
    s.undo()
    await s.operation?.value
    XCTAssertEqual(s.duration, 3)
    s.undo()
    await s.operation?.value
    XCTAssertEqual(s.cut, c)
    s.seek(1.25)
    s.splitHere()
    await s.operation?.value
    XCTAssertEqual(s.cut.clips.map(\.duration), [1.25, 1.75, 3])
    XCTAssertEqual(s.cut.notes, c.notes)
    XCTAssertTrue(s.activity.isEmpty)
  }

  @MainActor func testTrimmedAudioAndExport() async throws {
    let c = ReelTests.fixture
    let layer = LayerTrack(url: c.clips[0].url, video: true, at: 0.5)
    let s = Studio(restore: false)
    var cut = c
    cut.layers = [layer]
    s.project = Project(name: "Clip", cuts: [cut])
    s.setMovie(try await Movie.assemble(cut), cut: cut)
    s.edit(.layer(layer.id), .start, at: 1.25)
    await s.operation?.value
    XCTAssertEqual(s.cut.layers[0].sourceIn, 0.75)
    XCTAssertEqual(s.movie?.lengths[layer.id], 2.25)
    s.edit(.layer(layer.id), .split, at: 2)
    await s.operation?.value
    XCTAssertEqual(s.cut.layers.map(\.span), [0.75, 1.5])
    let output = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".mp4")
    defer { try? FileManager.default.removeItem(at: output) }
    let sample = ReelTests.source.appendingPathComponent("v1.mp4")
    let wav = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: wav) }
    let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
    let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100 * 3))
    pcm.frameLength = pcm.frameCapacity
    for i in 0..<Int(pcm.frameLength) { pcm.floatChannelData![0][i] = 0.1 * sin(Float(i) / 3) }
    do {
      let f = try AVAudioFile(forWriting: wav, settings: format.settings)
      try f.write(from: pcm)
    }
    let source = Cut(clips: [Clip(url: sample, length: 3)], music: wav)
    let withAudio = try await Movie.assemble(source)
    try await withAudio.export(to: output)
    let original = Clip(url: output, start: 0.25, length: 2, speed: 2)
    let clip = Cut(clips: [original])
    s.project = Project(name: "Audio", cuts: [clip])
    s.setMovie(try await Movie.assemble(clip), cut: clip)
    s.edit(.voice(original.id), .start, at: 0.25)
    await s.operation?.value
    XCTAssertNil(s.problem)
    XCTAssertEqual(s.duration, 1)
    XCTAssertNil(s.movie?.voiceTrack)
    let audio = try XCTUnwrap(s.cut.layers.first)
    XCTAssertEqual(audio.sourceIn, 0.75)
    XCTAssertEqual(audio.playbackRate, 2)
    XCTAssertEqual(audio.at, 0.25)
    XCTAssertEqual(audio.span, 0.75)
    XCTAssertEqual(s.movie?.soundTracks.count, 1)
    s.edit(.layer(audio.id), .end, at: 0.75)
    await s.operation?.value
    XCTAssertEqual(s.cut.layers.first?.span, 0.5)
    let result = try XCTUnwrap(s.movie)
    let final = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".mp4")
    defer { try? FileManager.default.removeItem(at: final) }
    try await result.export(to: final)
    let exported = AVURLAsset(url: final)
    let d = try await exported.load(.duration)
    XCTAssertEqual(d.seconds, 1, accuracy: 0.04)
    let tracks = try await exported.loadTracks(withMediaType: .audio)
    XCTAssertEqual(tracks.count, 1)
  }

  func testSolidValidation() async throws {
    let a = Artwork(
      title: "3D", start: 0, end: 1, code: "solid('box',W/2,H/2,0,20,20,20,0,t,0,'#0000ff');",
      renderer: "blender")
    let size = CGSize(width: 400, height: 250)
    let frames = try await Drawing.compute(a, size: size, fps: 24, count: 24)
    try BlenderLayer.validate(frames, size: size)
    XCTAssertThrowsError(try BlenderLayer.validate(frames + [[]], size: size))
    XCTAssertThrowsError(
      try BlenderLayer.validate([Array(repeating: frames[0][0], count: 65)], size: size))
  }
}
