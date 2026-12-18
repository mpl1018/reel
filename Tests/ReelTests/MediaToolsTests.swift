import AVFoundation
import XCTest

@testable import Reel

final class MediaToolsTests: XCTestCase {
  @MainActor func testDropLayerAndUndo() async throws {
    let c = ReelTests.fixture
    let s = Studio(restore: false)
    s.project = Project(name: "Vídeo", cuts: [c])
    s.duration = c.duration
    s.add([c.clips[0].url], layerAt: 1.25)
    await s.operation?.value
    XCTAssertNil(s.problem)
    XCTAssertEqual(s.cut.layers.first?.at, 1.25)
    XCTAssertEqual(s.cut.clips, c.clips)
    XCTAssertEqual(s.time, 1.25)
    s.undo()
    await s.operation?.value
    XCTAssertEqual(s.cut, c)
    s.undo(redo: true)
    await s.operation?.value
    XCTAssertEqual(s.cut.layers.first?.at, 1.25)
    s.pause()
  }

  @MainActor func testChatDraft() async throws {
    let c = ReelTests.fixture
    let s = Studio(restore: false)
    s.project = Project(name: "Adjuntos", cuts: [c])
    s.movie = try await Movie.assemble(c)
    s.attach([c.clips[0].url])
    await s.operation?.value
    XCTAssertEqual(s.references.first?.samples.count, 6)
    XCTAssertTrue(s.hasMessage)
    s.submit()
    XCTAssertEqual(s.sheet, .settings)
    XCTAssertEqual(s.references.count, 1)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".pdf")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("%PDF-1.6".utf8).write(to: file)
    s.attach([file])
    await s.operation?.value
    XCTAssertNotNil(s.problem)
    XCTAssertEqual(s.references.count, 1)
  }

  func testChatMedia() async throws {
    let c = ReelTests.fixture
    let m = try await Movie.assemble(c)
    let ref = try await Reference.read(c.clips[0].url)
    XCTAssertEqual(ref.samples.count, 6)
    XCTAssertEqual(ref.duration ?? 0, 3, accuracy: 0.01)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".jpg")
    defer { try? FileManager.default.removeItem(at: file) }
    try ref.samples[0].jpeg.write(to: file)
    let photo = try await Reference.read(file)
    XCTAssertNil(photo.duration)
    XCTAssertEqual(photo.samples.count, 1)
    let r = try await Assistant.makeRequest(
      connection: AIConnection(token: "fake", model: "test", plan: true), prompt: "Referencias",
      cut: c, notes: [], at: 0, movie: m, frames: false, history: [], references: [photo, ref])
    let data = String(decoding: try XCTUnwrap(r.httpBody), as: UTF8.self)
    XCTAssertEqual(data.components(separatedBy: "input_image").count, 8)
    XCTAssertFalse(data.contains("input_video"))
    XCTAssertFalse(data.contains(file.lastPathComponent))
    XCTAssertFalse(data.contains("/Users/"))
    XCTAssertTrue(data.contains("sampled video"))
  }

  func testOutputFormatsAndFrameRate() async throws {
    let source = ReelTests.fixture
    var c = Cut(clips: [source.clips[0]])
    c.clips[0].length = 1
    for (r, rate, mov, hevc) in [
      (720, 30, false, false), (1080, 25, true, false), (2160, 24, false, true),
      (480, 60, false, false),
    ] {
      let opts = ExportOptions(resolution: r, fps: rate, mov: mov, hevc: hevc)
      let movie = try await Movie.assemble(c, options: opts)
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString + opts.suffix)
      defer { try? FileManager.default.removeItem(at: url) }
      do { try await movie.export(to: url, options: opts) { _ in } } catch {
        XCTFail("Export failed for \(opts): \(error)")
        continue
      }
      let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
      let track = try XCTUnwrap(tracks.first)
      let (size, fps, descriptions) = try await track.load(
        .naturalSize, .nominalFrameRate, .formatDescriptions)
      XCTAssertEqual(size.height, Double(r))
      XCTAssertEqual(fps, Float(rate), accuracy: 0.01)
      XCTAssertEqual(
        descriptions.first?.mediaSubType.rawValue,
        hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264)
    }
  }

  func testLayersAndAudioMix() async throws {
    var c = ReelTests.fixture
    let wav = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".wav")
    let out = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".mp4")
    defer { for f in [wav, out] { try? FileManager.default.removeItem(at: f) } }
    let fmt = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
    let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100))
    pcm.frameLength = 44100
    for i in 0..<44100 { pcm.floatChannelData![0][i] = 0.1 * sin(Float(i) / 3) }
    do {
      let file = try AVAudioFile(forWriting: wav, settings: fmt.settings)
      try file.write(from: pcm)
    }
    c.music = wav
    c.layers = [
      LayerTrack(url: c.clips[1].url, video: true, at: 1.75),
      LayerTrack(url: wav, video: false, at: 3),
    ]
    let movie = try await Movie.assemble(c)
    XCTAssertEqual(
      movie.video.instructions.compactMap {
        ($0 as? AVVideoCompositionInstruction)?.layerInstructions.count
      }, [1, 2, 2, 1])
    XCTAssertEqual(movie.musicLength, 1)
    XCTAssertEqual(movie.mix.inputParameters.count, 2)
    XCTAssertEqual(movie.lengths[c.layers[0].id], 3)
    XCTAssertEqual(movie.lengths[c.layers[1].id], 1)
    try await movie.export(to: out)
    let output = AVURLAsset(url: out)
    let duration = try await output.load(.duration)
    XCTAssertEqual(duration.seconds, 6, accuracy: 0.04)
    let tracks = try await output.loadTracks(withMediaType: .audio)
    XCTAssertFalse(tracks.isEmpty)
    c.layers[0].hidden = true
    c.layers[1].muted = true
    let hidden = try await Movie.assemble(c)
    XCTAssertEqual(
      hidden.video.instructions.compactMap {
        ($0 as? AVVideoCompositionInstruction)?.layerInstructions.count
      }, [1, 1])
    XCTAssertEqual(hidden.mix.inputParameters.count, 1)
    let roundtrip = try JSONDecoder().decode(Cut.self, from: JSONEncoder().encode(c))
    XCTAssertEqual(roundtrip, c)
  }
}
