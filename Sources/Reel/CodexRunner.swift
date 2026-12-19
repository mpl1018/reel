import Foundation

enum CodexRunner {
  static var hasLogin: Bool {
    let home =
      ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    return FileManager.default.fileExists(atPath: home.appendingPathComponent("auth.json").path)
  }
  static var installed: URL? {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return [
      "/opt/homebrew/bin/codex", "/usr/local/bin/codex", home + "/.local/bin/codex",
      "/Applications/Codex.app/Contents/Resources/codex",
      "/Applications/ChatGPT.app/Contents/Resources/codex",
      "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
    ]
    .first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
  }

  static func arguments(
    folder: URL, model: String, images: [String],
    workspace: SharedWorkspace? = nil
  ) -> [String] {
    let root = workspace?.folder ?? folder
    let prefix = workspace == nil ? "" : "Sessions/" + folder.lastPathComponent + "/"
    var args = [
      "exec", "--ignore-user-config", "--skip-git-repo-check",
      "--sandbox", "workspace-write", "-c", "sandbox_workspace_write.network_access=false",
      "-c", "sandbox_workspace_write.exclude_slash_tmp=true",
      "-c", "sandbox_workspace_write.exclude_tmpdir_env_var=true",
      "--cd", root.path, "--model", model, "--json", "--output-last-message", prefix + "Reply.txt",
    ]
    if workspace == nil { args.append("--ephemeral") }
    if let id = workspace?.thread { args += ["resume", id] }
    return args + images.flatMap { ["--image", prefix + $0] } + ["-"]
  }

  static func status(_ data: Data) -> String? {
    guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let item = event["item"] as? [String: Any], let type = item["type"] as? String
    else { return nil }
    if type == "agent_message", let text = item["text"] as? String {
      return String(text.prefix(1200))
    }
    if type == "file_change" { return "Updating files in the working copy…" }
    guard type == "command_execution", event["type"] as? String == "item.started" else {
      return nil
    }
    let command = (item["command"] as? String ?? "").lowercased()
    if command.contains("blender") { return "Working in Blender…" }
    if command.contains("ffmpeg") { return "Processing video…" }
    return "Running code in the working copy…"
  }

  static func run(
    executable: URL, folder: URL, model: String, images: [String], prompt: String,
    workspace: SharedWorkspace? = nil, report: @escaping Report
  ) async throws -> String {
    let process = Process()
    process.executableURL = executable
    process.currentDirectoryURL = workspace?.folder ?? folder
    process.arguments = arguments(
      folder: folder, model: model, images: images, workspace: workspace)
    var env = ProcessInfo.processInfo.environment.filter {
      ["HOME", "USER", "LOGNAME", "LANG", "TMPDIR", "CODEX_HOME"].contains($0.key)
    }
    env["PATH"] =
      "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/Applications/Blender.app/Contents/MacOS"
    env["OMP_NUM_THREADS"] = "4"
    env["OPENBLAS_NUM_THREADS"] = "1"
    process.environment = env
    process.qualityOfService = .utility
    // Keep streams outside the editable directory. File-backed output avoids
    // pipe backpressure during long renders or large tool results.
    let fm = FileManager.default
    let log = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: log, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: log) }
    let renderer = try AgentBlender(
      job: folder, scratch: log.appendingPathComponent("renderer"), root: workspace?.folder)
    let input = log.appendingPathComponent("request")
    let events = log.appendingPathComponent("events")
    let errors = log.appendingPathComponent("errors")
    try Data(prompt.utf8).write(to: input)
    try Data().write(to: events)
    try Data().write(to: errors)
    process.standardInput = try FileHandle(forReadingFrom: input)
    process.standardOutput = try FileHandle(forWritingTo: events)
    process.standardError = try FileHandle(forWritingTo: errors)
    let stream = try FileHandle(forReadingFrom: events)
    defer { try? stream.close() }
    try Task.checkCancellation()
    try process.run()
    var buffer = Data()
    var errorMessage: String?
    do {
      while true {
        try Task.checkCancellation()
        try await renderer.poll(report: report)
        if let page = try stream.read(upToCount: 65536), !page.isEmpty {
          buffer.append(page)
          while let pos = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<pos])
            buffer.removeSubrange(...pos)
            if let message = status(line) { await report(.text(message)) }
            if let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = event["type"] as? String
            {
              if type == "error" { errorMessage = event["message"] as? String }
              if type == "thread.started", let workspace, let id = event["thread_id"] as? String {
                try workspace.rememberThread(id)
              }
            }
          }
          if buffer.count > 2_000_000 { buffer.removeAll() }
        } else if !process.isRunning {
          break
        } else {
          try await Task.sleep(nanoseconds: 200_000_000)
        }
      }
    } catch {
      if process.isRunning {
        let pid = process.processIdentifier
        let group = getpgid(pid) == pid
        process.interrupt()
        await Task.detached {
          try? await Task.sleep(nanoseconds: 700_000_000)
          if process.isRunning { kill(group ? -pid : pid, SIGKILL) }
        }.value
      }
      throw error
    }
    try Task.checkCancellation()
    guard process.terminationStatus == 0 else {
      let diagnostic = (try? String(contentsOf: errors, encoding: .utf8)) ?? ""
      let message = errorMessage ?? diagnostic.split(separator: "\n").last.map(String.init) ?? ""
      throw Problem(
        "Codex stopped. Check ‘codex login’ and your CLI version. " + String(message.prefix(380)))
    }
    let reply = folder.appendingPathComponent("Reply.txt")
    let info = try reply.resourceValues(forKeys: [
      .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey,
    ])
    guard info.isRegularFile == true, info.isSymbolicLink == false,
      (info.fileSize ?? Int.max) < 1_000_000
    else {
      throw Problem("Invalid response from Codex.")
    }
    return try String(contentsOf: reply, encoding: .utf8).trimmingCharacters(
      in: .whitespacesAndNewlines)
  }
}
