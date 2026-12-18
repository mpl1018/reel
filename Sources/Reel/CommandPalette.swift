import SwiftUI

enum AppCommand: String, Identifiable, CaseIterable {
  case saveAs = "Save Project As…"
  case export = "Export Video…"
  case new = "New Project…"
  case open = "Open Project…"
  case account = "ChatGPT Account…"

  var id: Self { self }

  var icon: String {
    switch self {
    case .saveAs: "square.and.arrow.down"
    case .export: "square.and.arrow.up"
    case .new: "doc.badge.plus"
    case .open: "folder"
    case .account: "person.crop.circle"
    }
  }

  var shortcut: String {
    switch self {
    case .saveAs: "⇧⌘S"
    case .export: "⌘E"
    case .new: "⌘N"
    case .open: "⌘O"
    case .account: "⌘,"
    }
  }

  static func matching(_ query: String, hasProject: Bool, hasVideo: Bool) -> [Self] {
    let terms = query.split(whereSeparator: \.isWhitespace)
    return allCases.filter { item in
      if !hasProject && (item == .saveAs || item == .export) { return false }
      if !hasVideo && item == .export { return false }
      let label = item.rawValue + (item == .account ? " settings connect sign in session model ajustes conectar sesión modelo" : "")
      return terms.allSatisfy { label.localizedStandardContains(String($0)) }
    }
  }

  @MainActor func perform(in studio: Studio) {
    switch self {
    case .saveAs: studio.saveAs()
    case .export: studio.sheet = .export
    case .new: studio.chooseFiles(new: true)
    case .open: studio.chooseFiles(document: true)
    case .account: studio.sheet = .settings
    }
  }
}

struct CommandPalette: View {
  @EnvironmentObject var s: Studio
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""
  @State private var selection = 0
  @State private var hover: AppCommand?
  @FocusState private var focused: Bool

  private func choose(_ item: AppCommand) {
    s.pendingCommand = item
    dismiss()
  }
  var body: some View {
    let matches = AppCommand.matching(query, hasProject: s.project != nil, hasVideo: s.duration > 0)
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.8))
        TextField("Search Reel commands", text: $query, prompt: Text(""))
          .overlay(alignment: .leading) {
            if query.isEmpty {
              Text("Search Reel commands…").foregroundStyle(.white.opacity(0.75))
                .allowsHitTesting(false).accessibilityHidden(true)
            }
          }
          .textFieldStyle(.plain).focused($focused)
          .onSubmit { if matches.indices.contains(selection) { choose(matches[selection]) } }
          .onKeyPress(.downArrow) {
            selection = min(max(0, matches.count - 1), selection + 1)
            return .handled
          }
          .onKeyPress(.upArrow) {
            selection = max(0, selection - 1)
            return .handled
          }
          .onChange(of: query) { _, _ in
            selection = 0
            hover = nil
          }
        Button {
          dismiss()
        } label: {
          Key("esc")
        }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Close")
      }.font(.system(size: 18)).padding(.horizontal, 20).frame(height: 60)
      Divider()
      VStack(spacing: 3) {
        ForEach(Array(matches.enumerated()), id: \.element.id) { i, item in
          let active = i == selection
          Button {
            choose(item)
          } label: {
            HStack(spacing: 13) {
              Image(systemName: item.icon).font(.system(size: 16, weight: .medium))
                .frame(width: 26).foregroundStyle(active ? accent : .white.opacity(0.84))
              Text(item.rawValue).font(.system(size: 16, weight: active ? .semibold : .medium))
              Spacer()
              Text(item.shortcut).font(.system(size: 14, weight: .medium)).foregroundStyle(
                .white.opacity(0.76))
            }.padding(.horizontal, 12).frame(height: 43)
              .background(
                .white.opacity(active ? 0.16 : (hover == item.id ? 0.08 : 0)),
                in: .rect(cornerRadius: 8)
              )
              .overlay(alignment: .leading) {
                if active { Capsule().fill(accent).frame(width: 3, height: 21) }
              }
              .contentShape(Rectangle())
          }.buttonStyle(.plain)
            .accessibilityAddTraits(active ? [.isSelected] : [])
            .onHover { inside in
              if inside { hover = item.id } else if hover == item.id { hover = nil }
            }
        }
        if matches.isEmpty {
          Text("No matches").foregroundStyle(.secondary).frame(
            maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .padding(10)
      .frame(height: s.project == nil ? 155 : (s.duration > 0 ? 247 : 201), alignment: .top)
      Divider()
      HStack(spacing: 7) {
        Image(systemName: "arrow.up.arrow.down")
        Text("Select")
        Spacer()
        Text("Open").fontWeight(.medium)
        Image(systemName: "return")
      }.font(.system(size: 13)).foregroundStyle(.white.opacity(0.86)).padding(.horizontal, 20)
        .frame(height: 46)
    }
    .frame(width: 500).background(Color(white: 0.125)).foregroundStyle(.white)
    .onAppear { focused = true }
    .onExitCommand { dismiss() }
  }
}
