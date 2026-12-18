import XCTest

@testable import Reel

final class AppCommandTests: XCTestCase {
  func testOnlyAvailableApplicationActions() {
    XCTAssertEqual(
      AppCommand.matching("", hasProject: false, hasVideo: false), [.new, .open, .account])
    XCTAssertEqual(
      AppCommand.matching("", hasProject: true, hasVideo: false), [.saveAs, .new, .open, .account])
    XCTAssertEqual(
      AppCommand.matching("", hasProject: true, hasVideo: true),
      [.saveAs, .export, .new, .open, .account])
  }

  func testCommandSearch() {
    XCTAssertEqual(AppCommand.matching("video exp", hasProject: true, hasVideo: true), [.export])
    XCTAssertEqual(AppCommand.matching("settings", hasProject: false, hasVideo: false), [.account])
    XCTAssertEqual(AppCommand.matching("ajustes", hasProject: false, hasVideo: false), [.account])
    XCTAssertTrue(AppCommand.matching("cortar", hasProject: true, hasVideo: true).isEmpty)
  }

  @MainActor func testApplicationCommandsKeepDraftAndMontage() {
    let studio = Studio(restore: false)
    let cut = ReelTests.fixture
    studio.project = Project(name: "Paleta", cuts: [cut])
    studio.duration = cut.duration
    studio.command = "Mi borrador"
    studio.openPalette()
    XCTAssertEqual(studio.sheet, .commands)
    XCTAssertNil(studio.pendingCommand)
    studio.sheet = nil
    AppCommand.export.perform(in: studio)
    XCTAssertEqual(studio.sheet, .export)
    XCTAssertEqual(studio.command, "Mi borrador")
    XCTAssertEqual(studio.cut, cut)
    XCTAssertNil(studio.operation)
  }

  @MainActor func testOpenDoesNotRewriteProject() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".reel")
    let defaults = UserDefaults.standard
    let recents = defaults.stringArray(forKey: "recentFiles")
    defer {
      try? FileManager.default.removeItem(at: file)
      defaults.set(recents, forKey: "recentFiles")
      defaults.removeObject(forKey: "projectName:" + file.path)
    }
    let project = Project(name: "Prueba", cuts: [ReelTests.fixture])
    let encoder = JSONEncoder()
    encoder.outputFormatting = .prettyPrinted
    let data = try encoder.encode(project)
    try data.write(to: file)
    let studio = Studio(restore: false)
    studio.open(file)
    await studio.operation?.value
    XCTAssertNil(studio.problem)
    XCTAssertEqual(studio.project?.cut, project.cut)
    XCTAssertEqual(studio.url, file)
    XCTAssertEqual(try Data(contentsOf: file), data)
  }
}
