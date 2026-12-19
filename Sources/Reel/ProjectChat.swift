import AppKit
import Foundation

extension SharedWorkspace {
  var sources: URL { folder.appendingPathComponent("Sources", isDirectory: true) }
  var inbox: URL { folder.appendingPathComponent("Inbox", isDirectory: true) }
  private var threadKey: String { "reelThread:" + folder.standardizedFileURL.path }
  private var pendingKey: String { "reelDesktop:" + folder.standardizedFileURL.path }
  var thread: String? {
    guard let id = UserDefaults.standard.string(forKey: threadKey), UUID(uuidString: id) != nil
    else { return nil }
    return id
  }
  func rememberThread(_ id: String) throws {
    guard UUID(uuidString: id) != nil, thread == nil || thread == id else {
      throw Problem("Codex opened a different chat. Start a new project chat to continue.")
    }
    UserDefaults.standard.set(id, forKey: threadKey)
    UserDefaults.standard.removeObject(forKey: pendingKey)
  }
  func resetChat() {
    UserDefaults.standard.removeObject(forKey: threadKey)
    UserDefaults.standard.removeObject(forKey: pendingKey)
  }
  func desktopLink(prompt: String = "") throws -> URL {
    var parts = URLComponents()
    parts.scheme = "codex"
    parts.host = "threads"
    parts.path = "/" + (thread ?? "new")
    if thread == nil {
      let text = prompt.isEmpty ? "Continue editing my Reel project." : prompt
      parts.queryItems = [
        URLQueryItem(name: "path", value: folder.path),
        URLQueryItem(
          name: "prompt",
          value: text
            + "\nRead README.md, Selection.txt and Project.reel. Return new tracks via Inbox/Tracks.json."
        ),
      ]
      parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(
        of: "+", with: "%2B")
    }
    guard let link = parts.url else { throw Problem("Couldn’t open the project chat.") }
    return link
  }

  func desktopOpened() {
    if thread == nil && UserDefaults.standard.object(forKey: pendingKey) == nil {
      UserDefaults.standard.set(floor(Date().timeIntervalSince1970), forKey: pendingKey)
    }
  }

  // Desktop-first chats have no ID in the URL until the user actually sends.
  // Never guess from --last or use a chat from another project.
  func findDesktopChat(using cli: URL?) async throws {
    let since = UserDefaults.standard.double(forKey: pendingKey)
    guard thread == nil, since > 0, let cli else { return }
    let ids = try await CodexRunner.localChats(executable: cli, folder: folder, since: since)
    try Task.checkCancellation()
    if ids.count > 1 {
      throw Problem(
        "Several new chats exist for this project. Choose New Chat in the project menu to start fresh."
      )
    }
    if let id = ids.first { try rememberThread(id) }
  }

  func prepareChat(legacy: AgentSources?) async throws {
    try checkFolders()
    let fm = FileManager.default
    if !fm.fileExists(atPath: sources.path), let legacy {
      let temp = try makeSession()
      defer { try? fm.removeItem(at: temp) }
      try legacy.stage(in: temp)
      try fm.moveItem(at: temp.appendingPathComponent("Sources"), to: sources)
    }
    for dir in [sources, inbox] {
      if !fm.fileExists(atPath: dir.path) {
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
      }
      try Self.checkDirectory(dir)
    }
    // Upgrade Reel's original readme in existing workspaces without replacing user notes.
    let readme = folder.appendingPathComponent("README.md")
    if let info = try? readme.resourceValues(forKeys: [
      .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
    ]),
      info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? Int.max) < 65536,
      let old = try? String(contentsOf: readme, encoding: .utf8), !old.contains("Inbox/Tracks.json")
    {
      try (Self.instructions + Handoff.trackFormat + "\n\n" + old).write(
        to: readme, atomically: true, encoding: .utf8)
    }
  }

  func makeSession() throws -> URL {
    try checkFolders()
    let job = sessions.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: job, withIntermediateDirectories: false)
    return job
  }

  func incoming() -> (URL, String)? {
    let file = inbox.appendingPathComponent("Tracks.json")
    guard (try? Self.checkDirectory(folder)) != nil, (try? Self.checkDirectory(inbox)) != nil,
      let info = try? file.resourceValues(forKeys: [
        .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
      ]),
      info.isRegularFile == true, info.isSymbolicLink == false,
      let size = info.fileSize, (1...131072).contains(size),
      let date = info.contentModificationDate,
      date.timeIntervalSinceNow < -0.75
    else { return nil }
    let tag = "\(size)|\(date.timeIntervalSince1970)"
    guard UserDefaults.standard.string(forKey: "reelInbox:" + folder.path) != tag else {
      return nil
    }
    return (file, tag)
  }
}

extension CodexRunner {
  static func localChats(executable: URL, folder: URL, since: Double) async throws -> [String] {
    // Ask the installed CLI for interactive chats in this exact working directory.
    // No transcript database access or global history fallback.
    let process = Process()
    process.executableURL = executable
    process.currentDirectoryURL = FileManager.default.temporaryDirectory
    process.arguments = ["app-server", "--stdio"]
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let failure = Problem("Couldn’t identify the desktop chat. Retry or choose New Chat in Reel.")
    func send(_ method: String, _ id: Int?, _ params: [String: Any]) throws {
      var message: [String: Any] = ["method": method, "params": params]
      if let id { message["id"] = id }
      var data = try JSONSerialization.data(withJSONObject: message)
      data.append(10)
      try input.fileHandleForWriting.write(contentsOf: data)
    }
    try process.run()
    let timeout = Task {
      try await Task.sleep(nanoseconds: 8_000_000_000)
      if process.isRunning { process.terminate() }
    }
    defer {
      timeout.cancel()
      try? input.fileHandleForWriting.close()
      if process.isRunning { process.terminate() }
    }
    try send("initialize", 1, ["clientInfo": ["name": "reel", "version": "1"]])
    for try await line in output.fileHandleForReading.bytes.lines {
      try Task.checkCancellation()
      guard
        let response = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
        let id = response["id"] as? Int
      else { continue }
      guard let result = response["result"] as? [String: Any] else { throw failure }
      if id == 1 {
        try send("initialized", nil, [:])
        try send(
          "thread/list", 2,
          [
            "cwd": folder.path, "limit": 4,
            "sourceKinds": ["vscode", "appServer", "cli"], "sortKey": "created_at",
          ])
      } else if id == 2, let rows = result["data"] as? [[String: Any]] {
        return rows.compactMap { row -> String? in
          guard let cwd = row["cwd"] as? String, cwd == folder.path,
            let created = row["createdAt"] as? Double, created >= since,
            let value = row["id"] as? String, UUID(uuidString: value) != nil
          else { return nil }
          return value
        }
      }
    }
    throw failure
  }
}

extension Studio {
  var sharedProject: SharedWorkspace? {
    guard let project, let url else { return nil }
    return SharedWorkspace.existing(for: url, project: project)
  }
  func prepareProject(_ p: Project, file: URL) async throws -> SharedWorkspace {
    let update = workspaceUpdates.removeValue(forKey: file)
    update?.cancel()
    await update?.value
    try Task.checkCancellation()
    let root = try FileManager.default.url(
      for: .moviesDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true
    ).appendingPathComponent("Reel", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let workspace = try await SharedWorkspace.prepare(p, file: file, root: root)
    workspace.connect(to: file, project: p)
    try await workspace.prepareChat(legacy: agentSources)
    objectWillChange.send()
    return workspace
  }

  func openProjectChat(finder: Bool = false) {
    guard canEdit, let p = project, let file = url else { return }
    pause()
    run("Opening project") { [self] in
      let workspace = try await prepareProject(p, file: file)
      if finder {
        NSWorkspace.shared.open(workspace.folder)
        return
      }
      try await workspace.findDesktopChat(using: agentExecutable)
      guard let app = Handoff.desktop else {
        NSWorkspace.shared.open(workspace.folder)
        throw Problem(
          "Install the Codex desktop app to open the chat. The project folder is ready.")
      }
      if let movie {
        let session = try workspace.makeSession()
        let edit = AgentEdit(
          project: p, movie: movie, time: time, notes: selectedNotes,
          references: references, sources: nil, question: command, history: [],
          model: PlanModel.astra)
        _ = try await edit.prepare(in: session, shared: workspace)
        try workspace.checkFolders()
        try ("Sessions/" + session.lastPathComponent + "/Context.json").write(
          to: workspace.folder.appendingPathComponent("Selection.txt"), atomically: true,
          encoding: .utf8)
      }
      let link = try workspace.desktopLink(prompt: String(command.prefix(1200)))
      workspace.desktopOpened()
      _ = try await NSWorkspace.shared.open(
        [link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
      useAgent = true
    }
  }

  func checkInbox() {
    guard canOpenPalette, !playing, command.isEmpty, references.isEmpty, !annotating,
      let workspace = sharedProject, let (manifest, tag) = workspace.incoming()
    else { return }
    if let data = try? Data(contentsOf: manifest),
      let incoming = try? JSONDecoder().decode(Handoff.TrackList.self, from: data),
      incoming.cutID != cut.id
    {
      return
    }
    run("Reviewing tracks from Codex") { [self] in
      do {
        try await reviewReturn(manifest)
      } catch {
        if !Task.isCancelled {
          UserDefaults.standard.set(tag, forKey: "reelInbox:" + workspace.folder.path)
        }
        throw error
      }
      UserDefaults.standard.set(tag, forKey: "reelInbox:" + workspace.folder.path)
    }
  }
}
