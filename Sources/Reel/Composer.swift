import SwiftUI

struct Composer: View {
  @EnvironmentObject var s: Studio
  var writing: FocusState<Bool>.Binding
  @FocusState private var noting: Bool
  @State private var showActivity = false
  @State private var hoveringFiles = false

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      if let job = s.activity.first, job.phase.running {
        live(job)
      } else {
        if !s.answer.isEmpty {
          HStack(spacing: 8) {
            ScrollView {
              Text(s.answer).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 48)
            if s.proposal == nil { Tool("xmark", "Close response") { s.answer = "" } }
          }
        }
        if let next = s.proposal {
          HStack(spacing: 12) {
            historyButton
            Text((s.needsFinalRender ? "Draft · " : "") + next.title).fontWeight(.medium).lineLimit(
              2)
            Spacer()
            Button(s.showingOriginal ? "Show edit" : "Show original") {
              s.compare(!s.showingOriginal)
            }
            Button("Discard") { s.compare(true, discard: true) }
            Button(s.needsFinalRender ? "Render & Apply" : "Apply") { s.apply() }.buttonStyle(
              .borderedProminent
            ).disabled(
              s.showingOriginal)
          }.disabled(s.busy).frame(height: 40)
        } else {
          context
          VStack(alignment: .leading, spacing: 0) {
            if !s.cut.notes.isEmpty || !s.references.isEmpty {
              attachments.padding(.top, 10).padding(.horizontal, 11)
            }
            if let draft = s.draft, draft.rect == nil {
              noteInput(draft)
            } else {
              messageInput
            }
          }
          .background(surface, in: .rect(cornerRadius: 14))
          .overlay(
            RoundedRectangle(cornerRadius: 14).stroke(
              hoveringFiles ? accent : .white.opacity(writing.wrappedValue || noting ? 0.28 : 0.11))
          )
          .dropDestination(for: URL.self) { urls, _ in
            s.attach(urls)
            return true
          } isTargeted: {
            hoveringFiles = $0
          }
        }
      }
    }
    .frame(maxWidth: 790).frame(maxWidth: .infinity)
    .popover(isPresented: $showActivity, arrowEdge: .top) { RequestHistory() }
  }

  @ViewBuilder var historyButton: some View {
    if !s.activity.isEmpty {
      Button {
        showActivity = true
      } label: {
        Label("Activity", systemImage: "clock.arrow.circlepath")
      }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
        .help("View requests from this session")
    }
  }

  var context: some View {
    HStack(spacing: 9) {
      Button {
        s.sheet = .settings
      } label: {
        HStack(spacing: 4) {
          Text(s.useAgent ? (s.account?.selected?.display_name ?? "GPT-6.3-Astra") : s.aiName)
            .fontWeight(.medium)
          Image(systemName: "chevron.down").font(.system(size: 9))
        }
      }.buttonStyle(.plain).foregroundStyle(s.ready || s.useAgent ? Color.primary : accent)
        .disabled(!s.canEdit)
      Toggle(
        "Codex",
        isOn: Binding(
          get: { s.useAgent },
          set: {
            s.useAgent = $0
            UserDefaults.standard.set($0, forKey: "reelUseCodex")
          })
      ).toggleStyle(.checkbox).disabled(!s.canEdit)
        .help(
          "Use your Codex CLI login. All versions, notes, attachments and full media are available in a shared working copy."
        )
      if s.useAgent {
        Menu {
          Button("Show Project Folder") { s.openProjectChat(finder: true) }
          Button("Add Project Files…") { s.chooseAgentSources() }
          if let workspace = s.sharedProject {
            Divider()
            Button("New Chat") {
              workspace.resetChat()
              s.history = []
              s.answer = ""
              s.activity = []
            }
            Button("Disconnect Folder") { s.disconnectWorkspace() }
          }
        } label: {
          Label("Project files", systemImage: "folder")
        }.menuStyle(.borderlessButton).fixedSize().disabled(!s.canEdit)
      } else if s.ready {
        Text(s.usingKey ? "Paid API" : "ChatGPT plan")
        if s.onPlan && !s.usingKey { Link("Manage usage", destination: Studio.usageURL) }
      }
      if !s.useAgent {
        Toggle("Fast preview", isOn: $s.fastPreview)
          .toggleStyle(.checkbox).disabled(!s.canEdit)
          .help(
            "Preview generated graphics and Blender scenes at half resolution. Render at full quality on approval."
          )
      }
      Spacer(minLength: 4)
      if s.useAgent {
        Text("Full project").help(
          "All versions, notes, library items, full media and attachments are available to Codex. Apply edits to save a new version."
        )
      } else {
        ViewThatFits(in: .horizontal) {
          Text(s.contextLabel).fixedSize()
          Text("Frames as needed")
        }.help(s.contextLabel)
      }
      historyButton
    }.font(.caption).lineLimit(1).foregroundStyle(.secondary).padding(.horizontal, 4)
  }

  var attachments: some View {
    ScrollViewReader { reader in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(s.references) { ref in
            HStack(spacing: 6) {
              Image(decorative: ref.thumbnail, scale: 1).resizable().scaledToFill().frame(
                width: 36, height: 26
              ).clipShape(.rect(cornerRadius: 5))
              Text(ref.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 112).help(
                ref.name)
              if ref.duration != nil { Text(ref.label).foregroundStyle(.secondary) }
              Button {
                s.references.removeAll { $0.id == ref.id }
              } label: {
                Image(systemName: "xmark")
              }.buttonStyle(.plain).help("Remove attachment")
            }.font(.caption).padding(.trailing, 8).frame(height: 28).background(
              .white.opacity(0.08), in: .rect(cornerRadius: 6)
            ).id(ref.id)
          }
          ForEach(Array(s.cut.notes.enumerated()), id: \.element.id) { index, note in
            attachment(note, number: index + 1).id(note.id)
          }
        }
      }.onChange(of: s.references.count) { old, new in
        if new > old, let id = s.references.last?.id { reader.scrollTo(id, anchor: .leading) }
      }.onChange(of: s.cut.notes.count) { old, new in
        if new > old, let id = s.cut.notes.last?.id { reader.scrollTo(id, anchor: .trailing) }
      }
    }.frame(height: 28).disabled(!s.canEdit)
  }

  func attachment(_ note: Note, number: Int) -> some View {
    let included = !s.excludedNotes.contains(note.id)
    let done = !included && s.cut.handledNotes?.contains(note.id) == true
    return HStack(spacing: 6) {
      Button {
        if included { s.excludedNotes.insert(note.id) } else { s.excludedNotes.remove(note.id) }
      } label: {
        Image(
          systemName: included ? "checkmark.circle.fill" : (done ? "checkmark.circle" : "circle")
        )
        .foregroundStyle(included ? accent : Color.secondary).font(.system(size: 14))
      }.buttonStyle(.plain).help(
        included
          ? "Exclude from message"
          : (done ? "Already sent · Include again" : "Include in message")
      )
      .accessibilityLabel(included ? "Exclude note \(number)" : "Include note \(number)")
      Button {
        s.pause()
        s.seek(note.at)
      } label: {
        HStack(spacing: 5) {
          Text("\(number)").fontWeight(.semibold)
          Text(note.timeLabel).monospacedDigit().foregroundStyle(.secondary)
          if done { Text("Sent").fontWeight(.medium) }
          Text(note.text).lineLimit(1).frame(maxWidth: 135, alignment: .leading)
        }.opacity(included ? 1 : 0.48)
      }.buttonStyle(.plain).help(note.text + "\nGo to frame")
      Menu {
        Button("Edit note") { s.annotate(edit: note) }
        Button("Delete note", role: .destructive) { s.removeNote(note.id) }
      } label: {
        Image(systemName: "ellipsis")
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .accessibilityLabel("Note \(number) options")
    }.font(.caption).padding(.horizontal, 8).frame(height: 28)
      .background(.white.opacity(included ? 0.085 : 0.035), in: .rect(cornerRadius: 7))
  }

  func noteInput(_ note: Note) -> some View {
    HStack(spacing: 10) {
      Label(note.timeLabel, systemImage: note.rect == nil ? "clock" : "viewfinder")
        .font(.caption).monospacedDigit().foregroundStyle(accent)
      TextField(
        note.end == nil ? "Write a note for this frame…" : "What should change in this range?",
        text: Binding(get: { s.draft?.text ?? "" }, set: { s.draft?.text = $0 })
      )
      .focused($noting).textFieldStyle(.plain).font(.system(size: 14))
      .onSubmit { s.storeNote() }
      .onExitCommand { s.draft = nil }
      .task(id: note.id) {
        await Task.yield()
        noting = true
      }
      Button("Cancel") { s.draft = nil }.buttonStyle(.plain).foregroundStyle(.secondary)
      Group {
        Button("Save") { s.storeNote() }
        Button("Send") { s.sendNote() }.keyboardShortcut(.return, modifiers: .command)
          .buttonStyle(.borderedProminent)
          .help("Send with the current message and selected attachments")
      }.disabled(note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }.padding(.leading, 14).padding(.trailing, 10).frame(height: 48)
  }

  var messageInput: some View {
    HStack(spacing: 6) {
      Menu {
        Button("Attach Photos or Videos…", systemImage: "photo.on.rectangle") {
          s.chooseReferences()
        }
        Button("Add Project Files…", systemImage: "folder.badge.plus") { s.chooseAgentSources() }
        Button("Add Note at Playhead", systemImage: "text.bubble") { s.annotate() }
        Button(
          s.selectedNotes.isEmpty
            ? "Attach Current Frame" : "Attach Frames from Notes", systemImage: "photo"
        ) {
          s.includeFrames = true
        }.disabled(s.includeFrames)
      } label: {
        Image(systemName: "plus").font(.system(size: 15, weight: .medium)).frame(
          width: 28, height: 28)
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.white).help(
        "Attach photos, videos or notes"
      ).accessibilityLabel("Attach")
      if s.includeFrames {
        Button {
          s.includeFrames = false
        } label: {
          Label("\(s.frameCount)", systemImage: "photo.fill")
        }.buttonStyle(.plain).foregroundStyle(accent).help("Remove timeline frames")
      }
      Divider().frame(height: 16).padding(.horizontal, 5)
      TextField(
        s.selectedNotes.isEmpty
          ? "Ask AI for an edit…" : "Add instructions or send your notes…", text: $s.command
      )
      .font(.system(size: 14)).textFieldStyle(.plain).focused(writing).onSubmit { send() }
      Button(action: send) {
        HStack(spacing: 5) {
          if !s.selectedNotes.isEmpty || !s.references.isEmpty {
            Text("Send").font(.system(size: 12, weight: .semibold))
          }
          Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
        }.foregroundStyle(bg).padding(
          .horizontal, s.selectedNotes.isEmpty && s.references.isEmpty ? 0 : 11
        )
        .frame(minWidth: 27, minHeight: 27)
        .background(.white.opacity(s.hasMessage ? 0.95 : 0.26), in: Capsule())
      }.buttonStyle(.plain).disabled(!s.hasMessage).help("Send to AI")
        .accessibilityLabel("Send to AI")
    }.padding(.leading, 8).padding(.trailing, 10).frame(height: 48).disabled(!s.canEdit)
  }

  func send() {
    guard s.hasMessage else { return }
    writing.wrappedValue = false
    s.submit()
  }

  func live(_ job: EditRequest) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 9) {
        if job.phase == .rendering || job.phase == .drawing {
          Image(systemName: "film").foregroundStyle(accent)
        } else {
          ProgressView().controlSize(.small)
        }
        Text(job.phase.rawValue).fontWeight(.medium)
        if job.phase == .rendering || job.phase == .drawing {
          Text("\(job.rendered) / \(job.total) frames").monospacedDigit()
        } else {
          Text(job.inspectedTimes.isEmpty ? job.model : job.inspectionLabel).foregroundStyle(
            .secondary)
        }
        Spacer()
        Text(job.started, style: .timer).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        historyButton
        Button {
          s.operation?.cancel()
        } label: {
          Label("Stop", systemImage: "stop.fill")
        }.controlSize(.small)
      }.font(.system(size: 12))
      if job.phase == .rendering || job.phase == .drawing, job.total > 0 {
        ProgressView(value: Double(job.rendered), total: Double(job.total)).tint(accent)
      }
      HStack(spacing: 12) {
        if let frame = job.thumbnail {
          Image(decorative: frame, scale: 2).resizable().scaledToFit()
            .frame(width: 100, height: 56).clipShape(.rect(cornerRadius: 5))
            .help("Last rendered frame")
        }
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            if !job.notes.isEmpty {
              Label("\(job.notes.count)", systemImage: "text.bubble")
            }
            Text(job.prompt).lineLimit(1)
          }.font(.caption).foregroundStyle(.secondary)
          ScrollView {
            Text(job.reply).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
          }.frame(height: 36).defaultScrollAnchor(.bottom, for: .sizeChanges)
        }
      }
    }.padding(14).background(surface, in: .rect(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(stroke))
  }
}

struct RequestHistory: View {
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject var s: Studio
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Session activity").font(.headline)
        Spacer()
        Tool("xmark", "Close activity") { dismiss() }
      }
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          ForEach(s.activity) { job in
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text("V\(job.version) · \(job.model)")
                Spacer()
                Text(job.started, style: .time)
              }.font(.caption).foregroundStyle(.secondary)
              Text(job.prompt).fontWeight(.medium)
              if !job.inspectedTimes.isEmpty {
                Label(job.inspectionLabel, systemImage: "film").font(.caption)
                Text(job.inspectedTimes.map(clock).joined(separator: " · ")).font(
                  .caption.monospacedDigit()
                ).foregroundStyle(.secondary)
              }
              if !job.files.isEmpty {
                Text(job.files.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
              }
              ForEach(job.notes) { note in
                Text(note.timeLabel + "   " + note.text).font(.caption).foregroundStyle(.secondary)
              }
              if !job.reply.isEmpty { Text(job.reply) }
              if let error = job.error { Text(error).foregroundStyle(accent) }
              DisclosureGroup(job.phase.rawValue) {
                ForEach(Array(job.steps.enumerated()), id: \.offset) { _, step in
                  HStack {
                    Image(systemName: step == job.phase ? "circle.fill" : "checkmark")
                      .frame(width: 14)
                    Text(step.rawValue)
                    if step == .rendering || step == .drawing {
                      Text("\(job.rendered)/\(job.total)")
                    }
                  }.font(.caption).foregroundStyle(.secondary).padding(.top, 3)
                }.frame(maxWidth: .infinity, alignment: .leading)
              }.font(.callout)
            }.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Divider()
          }
        }
      }
    }.padding(16).frame(width: 415, height: 350).onExitCommand { dismiss() }
  }
}
