import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Studio: ObservableObject {
  @Published var project: Project?
  @Published var recents = [URL]()
  @Published var playing = false
  @Published var duration = 0.0
  @Published var time = 0.0
  @Published var thumbs = [CGImage]()
  @Published var libraryOpen = false
  @Published var tracksOpen = true
  @Published var selection: TimelineTarget?
  @Published var zoom = 1.0
  @Published var references = [Reference]()
  @Published var exportProgress: Float?
  var pendingExport: ExportOptions?
  var pendingHandoff: Handoff?
  @Published var agentSources: AgentSources?
  @Published var useAgent = false
  var agentExecutable = CodexRunner.installed
  var workspaceUpdates = [URL: Task<Void, Never>]()
  @Published var exportOptions = ExportOptions()
  private var editableScene = false
  @Published var annotating = false
  @Published var draft: Note?
  @Published var command = ""
  @Published var answer = ""
  @Published var activity = [EditRequest]()
  var working: Bool { activity.first?.phase.running == true }
  var hasMessage: Bool {
    !references.isEmpty || !selectedNotes.isEmpty
      || !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  @Published var sheet: Sheet?
  @Published var problem: String?
  @Published var status: String?
  @Published var proposal: Cut?
  @Published var showingOriginal = false
  @Published var key = ""
  @Published var account: PlanAccount?
  @Published var connectionError: String?
  @Published var authStatus: String?
  @Published var welcome = false
  @Published var retryLogin = false
  @Published var excludedNotes = Set<UUID>()
  var authTask: Task<Void, Never>?
  let plans = PlanService()
  var onPlan: Bool { account?.tokens != nil }
  var ready: Bool { !key.isEmpty || (onPlan && account?.selected != nil && !retryLogin) }
  var usingKey: Bool { !key.isEmpty }
  var aiName: String {
    if usingKey { return "Astra · API" }
    if onPlan && !retryLogin { return account?.selected?.display_name ?? "Choose model" }
    return "Connect ChatGPT"
  }
  var selectedNotes: [Note] { cut.notes.filter { !excludedNotes.contains($0.id) } }
  var frameCount: Int { max(1, Set(selectedNotes.map(\.at)).count) }
  var contextLabel: String {
    let n = selectedNotes.count
    let notes = n == 0 ? "" : n == 1 ? " · 1 note" : " · \(n) notes"
    let frames =
      includeFrames
      ? (frameCount == 1 ? " · 1 full frame" : " · \(frameCount) full frames") : ""
    let messages =
      history.isEmpty || (n > 0 && command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      ? "" : " · \(min(history.count,4)) previous messages"
    return "AI can inspect frames" + notes + frames + messages
      + (editableScene ? " · 3D scene" : "")
  }
  @Published var includeFrames = false
  @Published var fastPreview = UserDefaults.standard.bool(forKey: "reelFastPreview") {
    didSet { UserDefaults.standard.set(fastPreview, forKey: "reelFastPreview") }
  }
  private enum FinalRender {
    case drawing([[Drawing.Mark]])
    case scene(ScenePlan)
  }
  private var finalRender: FinalRender?
  var needsFinalRender: Bool { finalRender != nil }
  private var pendingScene: URL?
  private var pendingDrawing: URL?
  private var pendingTracks: URL?
  private var reviewingReturn = false
  var pendingCommand: AppCommand?
  var canOpenPalette: Bool {
    canEdit && sheet == nil && problem == nil
  }
  func openPalette() {
    guard canOpenPalette else { return }
    pause()
    sheet = .commands
  }
  @Published var focusInput = false
  @Published var dragging = false
  enum Sheet: String, Identifiable {
    case commands, settings, rename, export, handoff, guide
    var id: String { rawValue }
  }
  let player = AVPlayer()
  var movie: Movie?
  var cut: Cut { showingOriginal ? project?.cut ?? Cut() : proposal ?? project?.cut ?? Cut() }
  var url: URL?
  @Published private var redoVersions = [Int]()
  var previousIndex: Int? { project.flatMap { $0.parentIndex(of: $0.active) } }
  var nextIndex: Int? {
    guard let p = project else { return nil }
    return redoVersions.last ?? p.cuts.indices.last { p.parentIndex(of: $0) == p.active }
  }
  var operation: Task<Void, Never>?
  private var thumbsTask: Task<Void, Never>?
  private var observers = [NSObjectProtocol]()
  private var observer: Any?
  var history = [String]()
  var busy: Bool { status != nil }
  var canEdit: Bool { !busy && authTask == nil && proposal == nil && draft == nil }
  var rate: Double { movie?.fps ?? 30 }
  var aspect: CGFloat {
    guard let s = movie?.video.renderSize else { return 16 / 9 }
    return s.width / s.height
  }
  static let documents = URL.applicationSupportDirectory.appendingPathComponent(
    "Reel/Projects", isDirectory: true)
  static var samples: [URL] {
    [1, 2].map { i in
      Bundle.main.url(forResource: "v\(i)", withExtension: "mp4")
        ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
          "demo/v\(i).mp4")
    }
  }
  init(restore: Bool = true) {
    if restore && UserDefaults.standard.bool(forKey: "reelPlanSaved") {
      do { account = try PlanVault.load() } catch { connectionError = error.localizedDescription }
    }
    refresh()
    observer = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 30), queue: .main
    ) { [weak self] now in
      Task { @MainActor in
        guard let self, self.playing, !self.dragging, now.seconds.isFinite else { return }
        self.time = min(now.seconds, self.duration)
      }
    }
    observers.append(
      NotificationCenter.default.addObserver(
        forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
      ) { [weak self] n in
        Task { @MainActor in
          guard let self, n.object as? AVPlayerItem === self.player.currentItem else { return }
          self.pause()
          self.seek(max(0, self.duration - 1 / self.rate))
        }
      })
  }
  func recentName(_ u: URL) -> String {
    if let name = UserDefaults.standard.string(forKey: "projectName:" + u.path) { return name }
    return u.deletingPathExtension().lastPathComponent
  }
  func refresh() {
    let paths = UserDefaults.standard.stringArray(forKey: "recentFiles") ?? []
    recents = paths.filter { FileManager.default.fileExists(atPath: $0) }.map {
      URL(fileURLWithPath: $0)
    }
  }
  func run(_ title: String, _ block: @escaping () async throws -> Void) {
    guard !busy else { return }
    status = title
    operation = Task {
      defer {
        status = nil
        operation = nil
      }
      do { try await block() } catch {
        if !Task.isCancelled { problem = error.localizedDescription }
      }
    }
  }
  func pause() {
    player.pause()
    playing = false
  }
  func toggle() {
    guard draft == nil, duration > 0 else { return }
    if playing {
      pause()
    } else {
      if time >= duration - 1.05 / rate { seek(0) }
      player.play()
      playing = true
    }
  }
  func seek(_ t: Double) {
    time = min(max(t, 0), max(0, duration - 0.0001))
    player.seek(to: seconds(time), toleranceBefore: .zero, toleranceAfter: .zero)
  }
  func step(_ delta: Double) {
    pause()
    seek(min(max(0, duration - 1 / rate), time + delta / rate))
  }
  func setMovie(_ m: Movie, cut c: Cut, at t: Double = 0) {
    pause()
    selection = nil
    movie = m
    editableScene = SceneRender.source(c) != nil

    duration = c.duration
    player.replaceCurrentItem(with: c.clips.isEmpty ? nil : m.playerItem())
    seek(min(t, max(0, duration - 1 / m.fps)))
    thumbsTask?.cancel()
    thumbs = []
    guard !c.clips.isEmpty else {
      libraryOpen = true
      return
    }
    thumbsTask = Task {
      for i in 0..<18 {
        if Task.isCancelled { return }
        guard let frame = try? await m.image(at: (Double(i) + 0.5) * c.duration / 18, width: 156),
          !Task.isCancelled
        else { return }
        thumbs.append(frame)
      }
    }
  }
  func home() {
    guard canEdit else { return }
    pause()
    thumbsTask?.cancel()
    thumbs = []
    player.replaceCurrentItem(with: nil)
    movie = nil
    project = nil
    agentSources = nil
    useAgent = false
    selection = nil
    url = nil
    time = 0
    duration = 0
    command = ""
    references = []
    answer = ""
    annotating = false
    excludedNotes = []
    history = []
    includeFrames = false
    activity = []
    refresh()
  }
  func save(_ target: URL? = nil) {
    guard let project, let path = target ?? url else { return }
    do {
      guard path.pathExtension.lowercased() == "reel",
        !project.files.contains(where: {
          $0.resolvingSymlinksInPath() == path.resolvingSymlinksInPath()
        })
      else {
        throw Problem("Save the project as a separate .reel file, away from the original media.")
      }
      try FileManager.default.createDirectory(at: Self.documents, withIntermediateDirectories: true)
      try JSONEncoder().encode(project).write(to: path, options: .atomic)
      if path != url, let agentSources { try agentSources.store(path, project) }
      url = path
      rememberProject(path, name: project.name)
      syncWorkspace(project, at: path)
    } catch { problem = "Couldn’t save the project. " + error.localizedDescription }
  }
  var hasWorkspace: Bool {
    guard let url, let project else { return false }
    return SharedWorkspace.existing(for: url, project: project) != nil
  }

  func disconnectWorkspace() {
    guard let url, let project else { return }
    workspaceUpdates.removeValue(forKey: url)?.cancel()
    SharedWorkspace.disconnect(url, project: project)
    useAgent = false
    objectWillChange.send()
  }

  private func syncWorkspace(_ project: Project, at path: URL) {
    guard let workspace = SharedWorkspace.existing(for: path, project: project) else { return }
    let previous = workspaceUpdates[path]
    previous?.cancel()
    workspaceUpdates[path] = Task { [weak self] in
      defer { if !Task.isCancelled { self?.workspaceUpdates[path] = nil } }
      await previous?.value
      do {
        try Task.checkCancellation()
        try await workspace.refresh(project)
      } catch {
        if !Task.isCancelled, self?.url == path {
          self?.problem =
            "Project saved, but the ChatGPT folder didn’t update. " + error.localizedDescription
        }
      }
    }
  }

  private func rememberProject(_ path: URL, name: String) {
    UserDefaults.standard.set(name, forKey: "projectName:" + path.path)
    let paths = [path.path] + recents.filter { $0 != path }.map(\.path)
    UserDefaults.standard.set(Array(paths.prefix(10)), forKey: "recentFiles")
    refresh()
  }
  func saveAs() {
    guard let p = project else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = p.name + ".reel"
    panel.allowedContentTypes = [UTType(filenameExtension: "reel") ?? .data]
    if panel.runModal() == .OK, let u = panel.url { save(u) }
  }
  func install(_ p: Project, at path: URL?, movie m: Movie) {
    redoVersions = []
    zoom = 1
    libraryOpen = false
    tracksOpen = true
    command = ""
    references = []
    answer = ""
    annotating = false
    excludedNotes = Set(p.cut.handledNotes ?? [])
    history = []
    includeFrames = false
    activity = []
    project = p
    url =
      path
      ?? Self.documents.appendingPathComponent(
        p.name.replacingOccurrences(of: "/", with: "-") + "-" + UUID().uuidString.prefix(6)
          + ".reel")
    agentSources = path.flatMap { AgentSources.load($0, p) }
    let enabled = UserDefaults.standard.object(forKey: "reelUseCodex") as? Bool
    useAgent =
      agentExecutable != nil
      && (enabled ?? (hasWorkspace || agentSources != nil || (!usingKey && CodexRunner.hasLogin)))
    setMovie(m, cut: p.cut)
    if let path {
      rememberProject(path, name: p.name)
      syncWorkspace(p, at: path)
    } else {
      save()
    }
  }
  func showSample() {
    guard canEdit else { return }
    run("Opening sample") { [self] in
      let (items, _) = try await Movie.scan(Self.samples)
      let clips = items.map(\.clip)
      guard clips.count == 2 else { throw Problem("Sample videos not found.") }
      let p = Project(
        name: "Low Tide",
        cuts: [
          Cut(clips: [clips[0]], title: "Full rotation"),
          Cut(clips: [clips[1]], title: "Slow rotation"),
        ])
      let m = try await Movie.assemble(p.cut)
      try Task.checkCancellation()
      install(p, at: nil, movie: m)
    }
  }
  func open(_ file: URL, result: URL? = nil) {
    guard canEdit else { return }
    run("Opening project") { [self] in
      let p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file))
      try p.validate()
      let missing = p.missingMedia(in: p.cut.files)
      guard let updated = try await recover(p, files: missing) else { return }
      let m = try await Movie.assemble(updated.cut)
      try Task.checkCancellation()
      install(updated, at: file, movie: m)
      if !missing.isEmpty { save() }
      if let result { try await reviewReturn(result) }
    }
  }

  func reviewReturn(_ result: URL) async throws {
    let folder = Self.documents.deletingLastPathComponent().appendingPathComponent(
      "Imports", isDirectory: true)
    if result.lastPathComponent == "Tracks.json" {
      let (next, dir) = try await Handoff.importTracks(result, onto: cut, root: folder)
      do {
        let first = next.layers.first { layer in !cut.layers.contains(layer) }
        try await previewNow(next, title: "Tracks from Codex", start: first?.at ?? time)
        pendingTracks = dir
        reviewingReturn = true
        tracksOpen = true
        answer = "Preview the returned tracks. Apply to save them in a new version."
      } catch {
        try? FileManager.default.removeItem(at: dir)
        throw error
      }
      return
    }
    let clip = try await Handoff.copyResult(result, into: folder)
    do {
      try Task.checkCancellation()
      try await previewNow(Cut(clips: [clip]), title: "Video from ChatGPT · single clip", start: 0)
      pendingDrawing = clip.url
      reviewingReturn = true
      answer =
        "Apply to create a new version. Your original tracks and notes remain in the previous version."
    } catch {
      Drawing.deleteTemp(clip.url)
      throw error
    }
  }

  func chooseFiles(new: Bool = false, document: Bool = false) {
    guard canEdit else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = !document
    panel.allowsMultipleSelection = !document
    panel.allowedContentTypes =
      document ? [UTType(filenameExtension: "reel") ?? .data] : [.movie, .audio, .folder]
    if !document && (useAgent || CodexRunner.hasLogin) {
      panel.message =
        "Use dedicated project folders. Codex includes project files and matching sidecars."
    }
    panel.prompt = document ? "Open" : "Import"
    if panel.runModal() == .OK {
      if document, let path = panel.url { open(path) } else { add(panel.urls, new: new) }
    }
  }
  func add(_ files: [URL], new: Bool = false, layerAt: Double? = nil) {
    guard canEdit, !files.isEmpty else { return }
    if files.count == 1, files[0].pathExtension.lowercased() == "reelback" {
      do {
        let file = try Handoff.project(for: files[0])
        let output = Handoff.resultURL(for: files[0])
        let result = FileManager.default.fileExists(atPath: output.path) ? output : nil
        let same = file.standardizedFileURL == url?.standardizedFileURL
        guard !same || result != nil else { return }
        guard (same || (command.isEmpty && references.isEmpty)) && sheet == nil else {
          throw Problem("Finish your draft or close the panel before returning from ChatGPT.")
        }
        if same, let result {
          run("Reviewing video from ChatGPT") { [self] in try await reviewReturn(result) }
        } else {
          open(file, result: result)
        }
      } catch { problem = error.localizedDescription }
      return
    }
    if files.count == 1, files[0].pathExtension.lowercased() == "reel" {
      open(files[0])
      return
    }
    run("Preparing files") { [self] in
      let (items, skipped) = try await Movie.scan(files)
      let fresh = new || project == nil
      if !fresh && items.isEmpty && useAgent {
        try await collectProjectFiles(files, media: [])
        answer = "Added to Project files."
        return
      }
      var c = fresh ? Cut() : cut
      let placement =
        fresh || c.clips.isEmpty
        ? nil : layerAt.map { min(max(0, $0), max(0, duration - 1 / rate)) }
      if let placement {
        guard !items.isEmpty else { throw Problem("Choose a supported video or audio file.") }
        c.layers += items.map { LayerTrack(url: $0.url, video: $0.video, at: placement) }
      } else {
        let clips = items.filter(\.video).map(\.clip)
        let sounds = items.filter { !$0.video }
        guard !clips.isEmpty || (!fresh && !sounds.isEmpty) else {
          throw Problem("Select at least one supported video.")
        }
        c.clips += clips
        for sound in sounds {
          if c.music == nil {
            c.music = sound.url
          } else {
            c.layers.append(LayerTrack(url: sound.url, video: false, at: 0))
          }
        }
      }
      let m = try await Movie.assemble(c)
      try Task.checkCancellation()
      if fresh {
        install(Project(name: c.clips.first?.name ?? "Project", cuts: [c]), at: nil, movie: m)
      } else {
        c.title = placement == nil ? "Add media" : "Add tracks"
        if placement != nil { tracksOpen = true }
        append(c)
        setMovie(m, cut: c, at: placement ?? time)
      }
      try await collectProjectFiles(files, media: items)
      if !useAgent && !skipped.isEmpty {
        problem =
          "Couldn’t import the following files.\n"
          + skipped.joined(separator: "\n")
      }
    }
  }
  func append(_ c: Cut) {
    guard var p = project else { return }
    redoVersions = []
    var next = c
    next.id = UUID()
    next.parent = p.cut.id
    p.cuts.append(next)
    p.active = p.cuts.count - 1
    project = p
    save()
  }
  func undo(redo: Bool = false) {
    guard let i = redo ? nextIndex : previousIndex else { return }
    select(i, stepping: true, redo: redo)
  }
  func select(_ index: Int, stepping: Bool = false, redo: Bool = false) {
    guard canEdit, let p = project, p.cuts.indices.contains(index) else { return }
    let c = p.cuts[index]
    run("Switching versions") { [self] in
      let missing = p.missingMedia(in: c.files)
      guard var updated = try await recover(p, files: missing) else { return }
      updated.active = index
      let m = try await Movie.assemble(updated.cut)
      try Task.checkCancellation()
      if stepping {
        if redo { _ = redoVersions.popLast() } else { redoVersions.append(p.active) }
      } else {
        redoVersions = []
      }
      project = updated
      setMovie(m, cut: updated.cut, at: time)
      answer = ""
      excludedNotes = Set(c.handledNotes ?? [])
      history = []
      save()
    }
  }
  func annotate(_ rect: CGRect? = nil, edit: Note? = nil) {
    guard !cut.clips.isEmpty, canEdit else { return }
    pause()
    annotating = false
    let n = edit ?? Note(at: time, rect: rect)
    seek(n.at)
    draft = n
  }
  func storeNote() {
    guard var n = draft else { return }
    n.text = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !n.text.isEmpty else { return }
    if let i = cut.notes.firstIndex(where: { $0.id == n.id }) {
      project?.cut.notes[i] = n
    } else {
      project?.cut.notes.append(n)
    }
    project?.cut.handledNotes?.removeAll { $0 == n.id }
    excludedNotes.remove(n.id)
    draft = nil
    save()
  }
  func sendNote(session: URLSession = OpenAITransport.shared) {
    guard draft != nil else { return }
    storeNote()
    // An empty draft stays open. Never send the other attachments on their own.
    guard draft == nil else { return }
    submit(session: session)
  }
  func removeNote(_ id: UUID) {
    guard canEdit else { return }
    project?.cut.handledNotes?.removeAll { $0 == id }
    excludedNotes.remove(id)
    project?.cut.notes.removeAll { $0.id == id }
    save()
  }
  func preview(_ c: Cut, title: String) {
    guard canEdit else { return }
    run("Preparing preview") { [self] in
      try await previewNow(c, title: title)
    }
  }
  private func previewNow(_ c: Cut, title: String, start: Double? = nil) async throws {
    let m = try await Movie.assemble(c)
    try Task.checkCancellation()
    var temp = c
    temp.title = title
    proposal = temp
    setMovie(m, cut: c, at: start ?? time)
  }
  func compare(_ original: Bool, discard: Bool = false) {
    guard let other = proposal, let p = project else { return }
    let c = original ? p.cut : other
    run("Loading preview") { [self] in
      let m = try await Movie.assemble(c)
      try Task.checkCancellation()
      showingOriginal = original
      setMovie(m, cut: c, at: time)
      if discard {
        if activity.first?.phase == .proposed {
          activity[0].update(.phase(.discarded))
          history = []
        }
        discardTemporaryMedia()
        reviewingReturn = false
        proposal = nil
        showingOriginal = false
        answer = ""
      }
    }
  }
  private func discardTemporaryMedia() {
    if let pendingDrawing { Drawing.deleteTemp(pendingDrawing) }
    if let pendingTracks { try? FileManager.default.removeItem(at: pendingTracks) }
    pendingTracks = nil
    if let pendingScene { try? FileManager.default.removeItem(at: pendingScene) }
    pendingDrawing = nil
    pendingScene = nil
    finalRender = nil
  }

  func apply() {
    guard let c = proposal, !showingOriginal, !busy else { return }
    guard let finalRender else {
      accept(c)
      return
    }
    guard let original = project?.cut, let movie else { return }
    pause()
    run("Rendering at full quality") { [self] in
      let progress: Report = { [weak self] update in
        if case .frames(let count, let total, _) = update, total > 0 {
          self?.exportProgress = Float(count) / Float(total)
        }
      }
      defer { exportProgress = nil }
      var full = c
      var file: URL?
      var folder: URL?
      var complete = false
      defer {
        if !complete {
          if let file { Drawing.deleteTemp(file) }
          if let folder { try? FileManager.default.removeItem(at: folder) }
        }
      }
      switch finalRender {
      case .drawing(let geometry):
        guard let draft = pendingDrawing,
          let index = c.layers.firstIndex(where: { $0.url == draft }),
          let art = c.layers[index].artwork
        else { throw Problem("Draft layer missing.") }
        let target = draft.deletingLastPathComponent().appendingPathComponent(
          UUID().uuidString + ".mov")
        file = target
        try await Drawing.render(art, movie: movie, to: target, cached: geometry, report: progress)
        full.layers[index].url = target
      case .scene(let plan):
        full = try await SceneRender.render(plan, on: original, report: progress)
        folder = full.clips.first?.url.deletingLastPathComponent()
      }
      let finalMovie = try await Movie.assemble(full)
      try Task.checkCancellation()
      setMovie(finalMovie, cut: full, at: time)
      discardTemporaryMedia()
      accept(full)
      complete = true
    }
  }

  private func accept(_ proposed: Cut) {
    var c = proposed
    if let job = activity.first, job.phase == .proposed {
      let sent = Set(job.notes.map(\.id))
      let handled = sent.union(c.handledNotes ?? [])
      c.handledNotes = c.notes.map(\.id).filter { handled.contains($0) }
      excludedNotes.formUnion(sent)
      activity[0].update(.phase(.applied))
    }
    append(c)
    pendingTracks = nil
    pendingScene = nil
    pendingDrawing = nil
    proposal = nil
    answer = ""
    if reviewingReturn {
      history = []
      excludedNotes.formIntersection(c.notes.map(\.id))
      excludedNotes.formUnion(c.handledNotes ?? [])
      reviewingReturn = false
    } else {
      command = ""
    }
  }
  func compose(_ text: String) {
    guard canEdit else { return }
    command = text
    if !useAgent && !ready { sheet = .settings } else { focusInput.toggle() }
  }
  func submit(session: URLSession = OpenAITransport.shared) {
    guard canEdit, !cut.clips.isEmpty, hasMessage, let movie else { return }
    let input = command.trimmingCharacters(in: .whitespacesAndNewlines)
    let attachments = references
    let notesOnly = input.isEmpty && !selectedNotes.isEmpty
    let q =
      notesOnly
      ? "Apply every selected note at its exact time. If any change is impossible, explain which one and make no changes. Respond in the language of the notes."
      : input.isEmpty
        ? "Describe the attached visual references without changing the timeline." : input
    guard useAgent || ready else {
      sheet = .settings
      return
    }
    let c = cut
    let t = time
    let notes = selectedNotes
    let quick = fastPreview
    let frames = includeFrames
    let context = input.isEmpty ? [] : history
    let label =
      notesOnly ? notes.map { $0.timeLabel + "  " + $0.text }.joined(separator: " · ") : q
    let agent =
      useAgent
      ? project.map {
        AgentEdit(
          project: $0, movie: movie, time: t, notes: notes, references: attachments,
          sources: agentSources, question: notesOnly ? "Apply the selected notes. " + label : q,
          history: context,
          model: account?.selected?.slug ?? PlanModel.astra)
      } : nil
    let request = EditRequest(
      prompt: label, model: agent.map { "Codex · " + $0.model } ?? aiName, notes: notes,
      version: (project?.active ?? 0) + 1,
      files: attachments.map { $0.name + " · " + $0.label })
    activity = [request] + activity.prefix(29)
    let report: Report = { [weak self] event in
      guard let self, self.activity.first?.id == request.id, self.working, !Task.isCancelled else {
        return
      }
      self.activity[0].update(event)
    }
    answer = ""
    annotating = false
    run("Requesting edits from " + request.model) { [self] in
      do {
        if let agent {
          try await runAgent(agent, report: report)
          return
        }
        let connection = try await self.connection()
        let output = try await VisualEngine.run(
          connection: connection, prompt: q, cut: c, notes: notes, notesOnly: notesOnly, at: t,
          movie: movie, history: context, references: attachments, includeFrames: frames,
          draft: quick,
          report: report, session: session)
        let suggestion = output.suggestion
        defer {
          if let file = output.created, pendingDrawing != file {
            Drawing.deleteTemp(file)
          }
        }
        try Task.checkCancellation()
        report(.text(suggestion.reply))
        report(.phase(.checking))
        try suggestion.validateCoverage(cut: c, notes: notes, notesOnly: notesOnly)
        let plan = try suggestion.scenePlan(on: c, notes: notes, playhead: t)
        if let next = output.preview, let art = suggestion.artwork {
          report(.phase(.previewing))
          try await previewNow(next, title: art.title, start: art.start)
          pendingDrawing = output.created
          if let geometry = output.geometry { finalRender = .drawing(geometry) }
          tracksOpen = true
        } else if let plan {
          let rendered = try await SceneRender.render(plan, on: c, draft: quick, report: report)
          let folder = rendered.clips[0].url.deletingLastPathComponent()
          defer { if pendingScene != folder { try? FileManager.default.removeItem(at: folder) } }
          report(.phase(.previewing))
          try await previewNow(rendered, title: plan.title, start: plan.previewTime)
          pendingScene = folder
          if quick { finalRender = .scene(plan) }
        } else if !suggestion.actions.isEmpty {
          let next = try suggestion.result(from: c, at: t)
          guard next != c else { throw Problem("Your timeline already includes this edit.") }
          report(.phase(.previewing))
          try await previewNow(
            next, title: suggestion.actions.map(\.description).joined(separator: " · "))
        } else if notesOnly {
          throw Problem("No changes. " + suggestion.reply)
        }
        history = Array((context + [q, suggestion.reply]).suffix(4))
        if let plan {
          answer =
            "Preview ready · " + clock(Double(plan.motion.frames.count) / 24)
            + " · Review the result before applying."
          if !plan.motion.events.isEmpty { toggle() }
        } else {
          answer = suggestion.reply
          if output.preview != nil { toggle() }
        }
        command = ""
        includeFrames = false
        references = []
        activity[0].update(.phase(proposal == nil ? .answered : .proposed))
      } catch {
        if Task.isCancelled {
          activity[0].update(.phase(.cancelled))
          answer = "Request canceled. Your message and notes are still here."
          return
        }
        activity[0].error = error.localizedDescription
        activity[0].update(.phase(.failed))
        if let service = error as? ServiceError {
          if case .signIn = service { retryLogin = true }
          connectionError = service.localizedDescription
          sheet = .settings
        }
        answer = error.localizedDescription
      }
    }
  }
  private func runAgent(_ edit: AgentEdit, report: @escaping Report) async throws {
    guard let agentExecutable else {
      throw Problem(
        "Install the Codex CLI, run ‘codex login’ and reopen Reel, or switch off Codex to use the built-in tools."
      )
    }
    pause()
    let shared: SharedWorkspace?
    let job: URL
    if let file = url {
      report(.phase(.copying))
      let workspace = try await prepareProject(edit.project, file: file)
      try await workspace.findDesktopChat(using: agentExecutable)
      shared = workspace
      job = try workspace.makeSession()
    } else {
      shared = nil
      job = URL.applicationSupportDirectory.appendingPathComponent(
        "Reel/Jobs/" + UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(
        at: job, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    defer { if shared == nil { try? FileManager.default.removeItem(at: job) } }
    let reply = try await edit.execute(
      in: job, executable: agentExecutable, shared: shared, report: report)
    try Task.checkCancellation()
    guard edit.project.cut.id == cut.id else {
      throw Problem("The timeline changed during this edit.")
    }
    let result = job.appendingPathComponent("Tracks.json")
    let delivered = FileManager.default.fileExists(atPath: result.path)
    if delivered {
      report(.phase(.checking))
      try await reviewReturn(result)
      reviewingReturn = false
      if let at = edit.notes.first?.at ?? proposal?.layers.last?.at { seek(at) }
      command = ""
      references = []
      includeFrames = false
    }
    if !delivered {
      command = ""
      references = []
      includeFrames = false
    }
    // Codex owns this conversation. Don't leak project replies into built-in requests.
    history = []
    answer =
      reply.isEmpty
      ? (delivered ? "Review the new tracks before applying." : "Codex returned no changes.")
      : reply
    report(.text(answer))
    report(.phase(delivered ? .proposed : .answered))
  }

  func export(review: Bool = false, options: ExportOptions = .init()) {
    guard canEdit, !cut.clips.isEmpty, let p = project, let movie else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [review ? .html : (options.mov ? .quickTimeMovie : .mpeg4Movie)]
    panel.nameFieldStringValue = p.name + (review ? " - Review.html" : options.suffix)
    if review {
      panel.message =
        "Includes this entire video and all notes (\(cut.notes.count)). Saved locally."
    }
    guard panel.runModal() == .OK, let dest = panel.url else { return }
    let originalFiles = p.files
    guard
      !originalFiles.contains(where: {
        $0.resolvingSymlinksInPath() == dest.resolvingSymlinksInPath()
      })
    else {
      problem = "Choose a different destination from the original."
      return
    }
    let notes = cut.notes
    run(review ? "Preparing review" : "Exporting video") { [self] in
      if review {
        try await Review.write(movie: movie, notes: notes, to: dest)
      } else {
        let tmp = dest.deletingLastPathComponent().appendingPathComponent(
          UUID().uuidString + options.suffix)
        defer { try? FileManager.default.removeItem(at: tmp) }
        defer { exportProgress = nil }
        exportProgress = 0
        let output = try await Movie.assemble(p.cut, options: options)
        try Task.checkCancellation()
        try await output.export(to: tmp, options: options) { [weak self] value in
          if self?.exportProgress != nil { self?.exportProgress = value }
        }
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: dest.path) {
          _ = try FileManager.default.replaceItemAt(dest, withItemAt: tmp)
        } else {
          try FileManager.default.moveItem(at: tmp, to: dest)
        }
      }
      answer = "Saved to " + dest.path
    }
  }
}
