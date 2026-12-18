import XCTest

@testable import Reel

final class DrawingTests: XCTestCase {
  func testAlpha() async throws {
    let c = ReelTests.fixture
    let m = try await Movie.assemble(c)
    let art = Artwork(
      title: "Test", start: 0.25, end: 1, code: "ellipse(0.25*W,H*0.25,40,40,'#00ff00');")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await Drawing.render(art, movie: m, to: url, report: { _ in })
    var next = c
    next.layers = [LayerTrack(url: url, video: true, at: 0.25, artwork: art)]
    let result = try await Movie.assemble(next)
    func pixel(_ frame: CGImage, _ x: Double, _ y: Double) throws -> [Int] {
      let ctx = try XCTUnwrap(
        CGContext(
          data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8,
          bytesPerRow: frame.width * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      ctx.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
      let b = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
      let k = (Int(Double(frame.height) * y) * frame.width + Int(Double(frame.width) * x)) * 4
      return (0...2).map { Int(b[k + $0]) }
    }
    let before = try await m.image(at: 0.5, width: 900)
    let after = try await result.image(at: 0.5, width: 900)
    let dot = try pixel(after, 0.25, 0.25)
    XCTAssertGreaterThan(dot[1], 200)
    XCTAssertLessThan(dot[0], 40)
    let old = try pixel(before, 0.7, 0.7)
    let new = try pixel(after, 0.7, 0.7)
    XCTAssertLessThan(zip(old, new).map { abs($0 - $1) }.max()!, 15)
  }
}
