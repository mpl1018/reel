import AppKit
import CryptoKit
import Foundation

// Only an explicit local selection can authorize copying source material.
// A downloaded .reel cannot supply a path to a directory on this Mac.
struct AgentSources: Codable, Equatable {
  let source: URL
  static func record(_ file: URL, _ project: Project) -> URL {
    let identity = file.standardizedFileURL.path + "|" + (project.cuts.first?.id.uuidString ?? "")
    let key = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    return URL.applicationSupportDirectory.appendingPathComponent("Reel/SourceLinks/\(key).json")
  }
  static func load(_ file: URL, _ project: Project) -> Self? {
    guard let data = try? Data(contentsOf: record(file, project)) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  func store(_ file: URL, _ project: Project) throws {
    let dest = Self.record(file, project)
    try FileManager.default.createDirectory(
      at: dest.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(self).write(to: dest, options: .atomic)
  }

  // Trusted additions can include arbitrary project formats. Do not copy
  // hidden items, symlinks, credentials or dependency caches.
  static func eligible(_ url: URL) -> Bool {
    let name = url.lastPathComponent.lowercased()
    return !name.hasPrefix(".")
      && ![
        "node_modules", "__pycache__", "venv", "id_rsa", "id_ed25519", "auth.json",
        "credentials.json", "secrets.json", "env",
      ].contains(name)
      && !["pem", "p12", "pfx", "key", "env", "keystore", "mobileprovision"].contains(
        url.pathExtension.lowercased())
  }

  @discardableResult func stage(in folder: URL, skipping: Set<URL> = []) throws -> Int {
    let fm = FileManager.default
    let dest = folder.appendingPathComponent("Sources", isDirectory: true)
    var count = 0
    var bytes = 0
    func copy(_ input: URL, _ output: URL, depth: Int) throws {
      try Task.checkCancellation()
      guard Self.eligible(input), !skipping.contains(input.standardizedFileURL) else { return }
      let info = try input.resourceValues(forKeys: [
        .isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey,
      ])
      guard info.isSymbolicLink == false, depth < 32 else {
        throw Problem("Choose project files without symbolic links.")
      }
      if info.isDirectory == true {
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        for child in try fm.contentsOfDirectory(
          at: input, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        {
          try copy(child, output.appendingPathComponent(child.lastPathComponent), depth: depth + 1)
        }
      } else if info.isRegularFile == true {
        count += 1
        bytes += info.fileSize ?? 0
        guard count <= 50000, bytes <= 64_000_000_000 else {
          throw Problem("Import up to 64 GB and 50,000 project files at a time.")
        }
        try fm.copyItem(at: input, to: output)
      }
    }
    let from = source.resolvingSymlinksInPath().path
    guard source.isFileURL, from != "/",
      !dest.resolvingSymlinksInPath().path.hasPrefix(from + "/")
    else { throw Problem("Select a dedicated project folder.") }
    if try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
      try copy(source, dest, depth: 0)
    } else {
      try fm.createDirectory(at: dest, withIntermediateDirectories: false)
      try copy(source, dest.appendingPathComponent(source.lastPathComponent), depth: 0)
    }
    guard count > 0 || !skipping.isEmpty else { throw Problem("No project files found.") }
    return count
  }
}

extension SharedWorkspace {
  func addFiles(_ files: [URL], skipping: Set<URL> = []) async throws {
    let fm = FileManager.default
    let temp = try makeSession()
    defer { try? fm.removeItem(at: temp) }
    var batch = [(URL, URL)]()
    var names = Set<String>()
    for file in files {
      let dir = temp.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: dir, withIntermediateDirectories: false)
      let count = try AgentSources(source: file).stage(in: dir, skipping: skipping)
      guard count > 0 else { continue }
      let staged = dir.appendingPathComponent("Sources")
      let isFolder = try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
      let copied = isFolder ? staged : staged.appendingPathComponent(file.lastPathComponent)
      var dest = sources.appendingPathComponent(file.lastPathComponent)
      var i = 1
      while fm.fileExists(atPath: dest.path)
        || !names.insert(dest.lastPathComponent.lowercased()).inserted
      {
        i += 1
        let stem = file.deletingPathExtension().lastPathComponent
        dest = sources.appendingPathComponent(
          stem + " (\(i))" + (file.pathExtension.isEmpty ? "" : "." + file.pathExtension))
      }
      batch.append((copied, dest))
    }
    try Task.checkCancellation()
    try checkFolders()
    try Self.checkDirectory(sources)
    for (from, to) in batch { try fm.moveItem(at: from, to: to) }
  }
}

extension Studio {
  func chooseAgentSources() {
    guard canEdit, let url, let project else { return }
    let panel = NSOpenPanel()
    panel.title = "Add project files"
    panel.message = "Choose files or dedicated project folders. Codex will work on copies."
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.prompt = "Add"
    guard panel.runModal() == .OK else { return }
    let files = panel.urls
    run("Adding project files") { [self] in
      let workspace = try await prepareProject(project, file: url)
      try await workspace.addFiles(files)
      useAgent = true
      answer = "Added to Project files · " + files.map(\.lastPathComponent).joined(separator: ", ")
    }
  }

  // Only inspect the exact files the user imported. Never crawl the parent
  // directory of an MP4 or infer access from paths in a downloaded .reel.
  func collectProjectFiles(_ urls: [URL], media: [MediaItem]) async throws {
    guard useAgent, let project, let url else { return }
    let existing = Set(media.map { $0.url.standardizedFileURL })
    var files = [URL]()
    for file in urls {
      if !existing.contains(file.standardizedFileURL) {
        if let root = sharedProject?.folder.resolvingSymlinksInPath().path,
          file.resolvingSymlinksInPath().path.hasPrefix(root + "/")
        {
          continue
        }
        files.append(file)
      } else {
        for ext in ["blend", "srt", "vtt", "ass", "fcpxml", "aep", "prproj"] {
          let sibling = file.deletingPathExtension().appendingPathExtension(ext)
          if (try? sibling.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            files.append(sibling)
          }
        }
      }
    }
    guard !files.isEmpty else { return }
    let workspace = try await prepareProject(project, file: url)
    try await workspace.addFiles(files, skipping: existing)
  }
}
