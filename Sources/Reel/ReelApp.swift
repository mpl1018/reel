import AVFoundation
import AppKit
import SwiftUI

let accent = Color(red: 1, green: 0.38, blue: 0.27)
let bg = Color(white: 0.096)
let surface = Color(white: 0.138)
let stroke = Color.white.opacity(0.095)

@main struct ReelApp: App {
  @StateObject private var studio = Studio()
  var body: some Scene {
    Window("Reel", id: "main") {
      Content().environmentObject(studio).preferredColorScheme(.dark)
        .onOpenURL { studio.add([$0]) }
        .task {
          while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { studio.checkInbox() }
          }
        }
        .onAppear {
          NSApp.setActivationPolicy(.regular)
          NSApp.activate(ignoringOtherApps: true)
          if CommandLine.arguments.contains("--example") { studio.showSample() }
        }
    }
    .windowStyle(.hiddenTitleBar).defaultSize(width: 1120, height: 768)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("Reel Commands…") { studio.openPalette() }.keyboardShortcut("k").disabled(
          !studio.canOpenPalette)
        Divider()
        Button(AppCommand.new.rawValue) { AppCommand.new.perform(in: studio) }.keyboardShortcut("n")
        Button(AppCommand.open.rawValue) { AppCommand.open.perform(in: studio) }.keyboardShortcut(
          "o")
        Button("Relink Media…") { studio.locateMedia() }.disabled(
          !studio.canOpenPalette || studio.project == nil)
        if studio.hasWorkspace {
          Button("Disconnect Codex Folder") { studio.disconnectWorkspace() }
            .disabled(!studio.canOpenPalette)
        }
        Button("Import…") { studio.importMedia() }.keyboardShortcut("i")
        Button(AppCommand.saveAs.rawValue) { AppCommand.saveAs.perform(in: studio) }
          .keyboardShortcut(
            "s", modifiers: [.command, .shift]
          ).disabled(studio.project == nil)
        Button(AppCommand.export.rawValue) { AppCommand.export.perform(in: studio) }
          .keyboardShortcut("e").disabled(
            studio.project == nil || !studio.canEdit || studio.duration == 0)
      }
      CommandGroup(replacing: .help) {
        Button("How Reel Works") { studio.sheet = .guide }.disabled(!studio.canOpenPalette)
      }
      CommandMenu("Timeline") {
        Button("Split at Playhead") { studio.splitHere() }.keyboardShortcut("b").disabled(
          !studio.canEdit || studio.duration == 0)
        Button("Delete Selection") { studio.deleteSelection() }.disabled(
          studio.selection == nil || !studio.canEdit)
        Divider()
        Button("Request an Edit") { studio.focusInput.toggle() }.keyboardShortcut("l")
        Button("New Note") { if studio.project != nil { studio.annotate() } }.keyboardShortcut(
          "m", modifiers: [.command, .shift])
        Button("Previous Version") { studio.select((studio.project?.active ?? 0) - 1) }
          .keyboardShortcut("[")
        Button("Next Version") { studio.select((studio.project?.active ?? 0) + 1) }
          .keyboardShortcut("]")
        Button(AppCommand.account.rawValue) { AppCommand.account.perform(in: studio) }
          .keyboardShortcut(",")
      }
    }
  }
}
struct Tool: View {
  let icon: String
  let label: String
  var on = false
  let action: () -> Void
  @State private var hovered = false
  init(_ icon: String, _ label: String, on: Bool = false, action: @escaping () -> Void) {
    self.icon = icon
    self.label = label
    self.on = on
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 14, weight: .medium))
        .foregroundStyle(on ? accent : .white.opacity(hovered ? 1 : 0.77))
        .frame(width: 30, height: 30).background(
          Color.white.opacity(hovered || on ? 0.075 : 0), in: .rect(cornerRadius: 7)
        ).contentShape(Rectangle())
    }
    .buttonStyle(.plain).onHover { hovered = $0 }.help(label).accessibilityLabel(label)
  }
}
struct Key: View {
  let text: String
  init(_ s: String) { text = s }
  var body: some View {
    Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(
      .horizontal, 6
    ).frame(height: 21).background(.white.opacity(0.06), in: .rect(cornerRadius: 5))
  }
}
struct Content: View {
  @EnvironmentObject var s: Studio
  @State var drop = false
  @State var monitor: Any?
  var body: some View {
    VStack(spacing: 0) {
      if s.project == nil { Home() } else { Editor() }
    }
    .frame(minWidth: 900, maxWidth: .infinity, minHeight: 625, maxHeight: .infinity)
    .background(bg).tint(accent).ignoresSafeArea()
    .overlay {
      if drop {
        RoundedRectangle(cornerRadius: 16).stroke(accent, lineWidth: 3).allowsHitTesting(false)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      s.add(urls)
      return true
    } isTargeted: {
      drop = $0
    }
    .overlay(alignment: .top) {
      if let status = s.status, !s.working {
        HStack {
          ProgressView().controlSize(.small)
          Text(status).font(.system(size: 12))
          if let value = s.exportProgress { Text("\(Int(value*100)) %").monospacedDigit() }
          Tool("xmark", "Cancel") { s.operation?.cancel() }
        }
        .padding(.leading, 12).padding(4).background(.regularMaterial, in: .capsule).shadow(
          radius: 10
        ).padding(.top, 49)
      }
    }
    .sheet(
      item: $s.sheet,
      onDismiss: {
        if let command = s.pendingCommand {
          s.pendingCommand = nil
          if s.canOpenPalette { command.perform(in: s) }
        }
        if let options = s.pendingHandoff {
          s.pendingHandoff = nil
          s.handoff(options)
        }
        if let options = s.pendingExport {
          s.pendingExport = nil
          s.export(options: options)
        }
      }
    ) { sheet in
      Group {
        if sheet == .guide {
          GettingStarted(embedded: false)
        } else if sheet == .handoff {
          HandoffView()
        } else if sheet == .export {
          ExportSettings()
        } else if sheet == .commands {
          CommandPalette()
        } else {
          Inspector(mode: sheet)
        }
      }.environmentObject(s).preferredColorScheme(.dark)
    }
    .alert(
      "Reel", isPresented: Binding(get: { s.problem != nil }, set: { if !$0 { s.problem = nil } })
    ) {
      Button("OK") { s.problem = nil }
    } message: {
      Text(s.problem ?? "")
    }
    .onAppear {
      guard monitor == nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
        if event.window?.isKeyWindow == true, s.canOpenPalette,
          event.modifierFlags.intersection([.command, .control, .option, .shift]) == [.control],
          event.charactersIgnoringModifiers?.lowercased() == "k"
        {
          s.openPalette()
          return nil
        }
        guard s.project != nil, s.sheet == nil, s.draft == nil, s.problem == nil,
          !(event.window?.firstResponder is NSTextView), event.window?.isKeyWindow == true,
          event.modifierFlags.intersection([.option, .control]).isEmpty
        else { return event }
        if event.modifierFlags.contains(.command) {
          if event.keyCode == 24 {
            s.zoomTimeline(2)
            return nil
          }
          if event.keyCode == 27 {
            s.zoomTimeline(0.5)
            return nil
          }
          if event.keyCode == 29 {
            s.zoom = 1
            return nil
          }
          guard event.charactersIgnoringModifiers?.lowercased() == "z" else { return event }
          if s.proposal != nil {
            s.compare(true, discard: true)
          } else {
            s.undo(redo: event.modifierFlags.contains(.shift))
          }
          return nil
        }
        switch event.keyCode {
        case 51 where s.selection != nil, 117 where s.selection != nil: s.deleteSelection()
        case 49: s.toggle()
        case 123: s.step(event.modifierFlags.contains(.shift) ? -5 : -1)
        case 124: s.step(event.modifierFlags.contains(.shift) ? 5 : 1)
        case 115:
          s.pause()
          s.seek(0)
        case 119:
          s.pause()
          s.seek(max(0, s.duration - 1 / s.rate))
        case 6 where event.modifierFlags.contains(.shift): s.zoom = 1
        case 53:
          s.annotating = false
          s.selection = nil
        default:
          if event.charactersIgnoringModifiers == "a" && s.canEdit {
            s.pause()
            s.annotating.toggle()
          } else {
            return event
          }
        }
        return nil
      }
    }
    .onDisappear {
      if let monitor {
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
      }
    }
  }
}
struct Home: View {
  @EnvironmentObject var s: Studio
  @AppStorage("reelGuideSeen") private var seen = false
  @State private var preview: CGImage?
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Spacer()
        Tool("questionmark.circle", "How Reel Works") { s.sheet = .guide }.disabled(s.busy)
        Tool("gearshape", "ChatGPT account") { s.sheet = .settings }
      }.padding(.trailing, 14).frame(height: 50)
      Spacer()
      if !seen && s.recents.isEmpty && !s.ready {
        GettingStarted(embedded: true).disabled(s.busy)
      } else {
        VStack(alignment: .leading, spacing: 22) {
          HStack(spacing: 11) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
            Text("Reel").font(.system(size: 32, weight: .semibold)).tracking(-1.3)
          }.padding(.bottom, 5)
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
              Text(s.ready ? s.aiName : "Edit with ChatGPT").font(
                .system(size: 15, weight: .semibold))
              Text(
                s.ready
                  ? (s.onPlan ? "Using your ChatGPT plan" : "OpenAI API · Pay as you go")
                  : "Ask for edits and send your notes to AI."
              ).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button(s.ready ? "Account" : "Connect ChatGPT") { s.sheet = .settings }.controlSize(
              .large)
          }
          VStack(spacing: 1) {
            launcher(
              "plus", "New Project", "Drop video and audio here or choose files", "⌘ N"
            ) { s.chooseFiles(new: true) }
            Divider().padding(.leading, 62)
            launcher("folder", "Open Project", "Continue from a .reel file", "⌘ O") {
              s.chooseFiles(document: true)
            }
          }.padding(5).background(surface, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(stroke))
          if !s.recents.isEmpty {
            Text("Recent Projects").font(.system(size: 12, weight: .medium)).foregroundStyle(
              .secondary)
            VStack(spacing: 1) {
              ForEach(s.recents.prefix(3), id: \.self) { u in
                Button {
                  s.open(u)
                } label: {
                  HStack {
                    Image(systemName: "film").foregroundStyle(.secondary)
                    Text(s.recentName(u)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?
                      .contentModificationDate
                    {
                      Text(date, style: .relative).foregroundStyle(.secondary).font(.caption)
                    }
                  }.padding(.vertical, 6).contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }
          }
          Button {
            s.showSample()
          } label: {
            HStack(spacing: 12) {
              Group {
                if let preview {
                  Image(decorative: preview, scale: 1).resizable().scaledToFill()
                } else {
                  Color.black
                }
              }
              .frame(width: 68, height: 40).clipShape(.rect(cornerRadius: 6))
              VStack(alignment: .leading, spacing: 3) {
                Text("Low Tide").fontWeight(.medium)
                Text("Sample project · 2 versions").font(.system(size: 12)).foregroundStyle(
                  .secondary)
              }
              Spacer()
              Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
            }.padding(.vertical, 6).padding(.horizontal, 3).contentShape(Rectangle())
          }.buttonStyle(.plain)
        }.frame(width: 480).disabled(s.busy)
      }
      Spacer()
      Color.clear.frame(height: 50)
    }.background(Color(white: 0.105))
      .task {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: Studio.samples[0]))
        g.maximumSize = CGSize(width: 240, height: 160)
        preview = try? await g.image(at: .zero).image
      }
  }
  func launcher(
    _ icon: String, _ title: String, _ detail: String, _ shortcut: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 16) {
        Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(
          width: 34, height: 34
        ).background(Color.white.opacity(0.065), in: .rect(cornerRadius: 9))
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.system(size: 15, weight: .medium))
          Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        Spacer()
        Key(shortcut)
      }.padding(.horizontal, 14).frame(height: 74).contentShape(Rectangle())
    }.buttonStyle(RowStyle())
  }
}
struct RowStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View { RowBody(config: configuration) }
  struct RowBody: View {
    let config: ButtonStyle.Configuration
    @State var hover = false
    var body: some View {
      config.label.background(.white.opacity(hover ? 0.05 : 0), in: .rect(cornerRadius: 11)).onHover
      { hover = $0 }.opacity(config.isPressed ? 0.6 : 1)
    }
  }
}
