import Foundation
import XCTest

@testable import Reel

final class SharedWorkspaceTests: XCTestCase {
  @MainActor func testSaveRefreshesSameWorkspaceWithoutTouchingSourcesOrOtherChats() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let file = root.appendingPathComponent("Original.reel")
    var cut = ReelTests.fixture
    let libraryItem = root.appendingPathComponent("Unused.mp4")
    try fm.copyItem(at: cut.clips[0].url, to: libraryItem)
    let original = try Data(contentsOf: libraryItem)
    let archived = cut
    cut.id = UUID()
    cut.clips.removeLast()
    cut.notes.removeLast()
    let project = Project(name: "Same", cuts: [archived, cut], active: 1, library: [libraryItem])
    let workspace = try await SharedWorkspace.prepare(project, file: file, root: root)
    workspace.connect(to: file, project: project)
    defer { SharedWorkspace.disconnect(file, project: project) }
    func snapshot() throws -> Project {
      let data = try Data(contentsOf: workspace.folder.appendingPathComponent("Project.reel"))
      return try JSONDecoder().decode(Project.self, from: data)
    }
    let before = try snapshot()
    XCTAssertEqual(before.active, 1)
    XCTAssertEqual(before.files.count, 3)
    XCTAssertTrue(before.files.allSatisfy { $0.path.hasPrefix(workspace.media.path + "/") })
    let copy = try XCTUnwrap(before.library?.first)
    XCTAssertEqual(try Data(contentsOf: copy), original)
    let inode = try fm.attributesOfItem(atPath: copy.path)[.systemFileNumber] as? NSNumber
    XCTAssertNotEqual(
      inode, try fm.attributesOfItem(atPath: libraryItem.path)[.systemFileNumber] as? NSNumber)
    let oldReturn = workspace.sessions.appendingPathComponent("V2")
    try fm.createDirectory(at: oldReturn, withIntermediateDirectories: false)
    let returned = oldReturn.appendingPathComponent("Tracks.json")
    try Data("pending".utf8).write(to: returned)
    let studio = Studio(restore: false)
    studio.project = project
    studio.url = file
    XCTAssertTrue(studio.hasWorkspace)
    let additional = root.appendingPathComponent("Added.mp4")
    try fm.copyItem(at: libraryItem, to: additional)
    studio.project?.library?.append(additional)
    studio.save()
    studio.project?.cut.notes[0].text = "Latest edit"
    studio.save()
    await studio.workspaceUpdates[file]?.value
    XCTAssertNil(studio.problem)
    let updated = try snapshot()
    XCTAssertEqual(updated.cut.notes.first?.text, "Latest edit")
    XCTAssertEqual(updated.files.count, 4)
    XCTAssertEqual(updated.library?.first, copy)
    XCTAssertEqual(
      inode, try fm.attributesOfItem(atPath: copy.path)[.systemFileNumber] as? NSNumber)
    let second = try await SharedWorkspace.prepare(
      try XCTUnwrap(studio.project), file: file, root: root)
    XCTAssertEqual(second.folder.path, workspace.folder.path)
    XCTAssertEqual(try Data(contentsOf: returned), Data("pending".utf8))
    XCTAssertNil(
      SharedWorkspace.existing(for: root.appendingPathComponent("Other.reel"), project: project))
    studio.disconnectWorkspace()
    XCTAssertFalse(studio.hasWorkspace)
    studio.project?.cut.notes[0].text = "After disconnect"
    studio.save()
    XCTAssertNil(studio.workspaceUpdates[file])
    XCTAssertEqual(try snapshot().cut.notes.first?.text, "Latest edit")
    try Data("modified copy".utf8).write(to: copy)
    XCTAssertEqual(try Data(contentsOf: libraryItem), original)
  }

  func testRefreshRejectsRedirectedMediaAndKeepsLastTimeline() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let file = root.appendingPathComponent("Original.reel")
    var project = Project(name: "Test", cuts: [ReelTests.fixture])
    let workspace = try await SharedWorkspace.prepare(project, file: file, root: root)
    let doc = workspace.folder.appendingPathComponent("Project.reel")
    let original = try Data(contentsOf: doc)
    let external = root.appendingPathComponent("External")
    try fm.createDirectory(at: external, withIntermediateDirectories: false)
    try fm.removeItem(at: workspace.media)
    try fm.createSymbolicLink(at: workspace.media, withDestinationURL: external)
    project.name = "Changed"
    do {
      try await workspace.refresh(project)
      XCTFail("Accepted a symlinked media directory")
    } catch {}
    XCTAssertEqual(try Data(contentsOf: doc), original)
    XCTAssertTrue(try fm.contentsOfDirectory(atPath: external.path).isEmpty)
  }
}
