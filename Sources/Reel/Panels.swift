import SwiftUI

struct Inspector: View {
  @EnvironmentObject var s: Studio
  @Environment(\.dismiss) var dismiss
  let mode: Studio.Sheet
  @State var input = ""
  @FocusState var focused: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      switch mode {
      case .export: EmptyView()
      case .settings: ConnectionView()
      case .rename:
        Text("Project name").font(.headline)
        TextField("Name", text: $input).onAppear { input = s.project?.name ?? "" }
        HStack {
          Spacer()
          Button("Save") {
            s.project?.name = input
            s.save()
            dismiss()
          }.keyboardShortcut(.defaultAction).disabled(
            input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      case .commands, .handoff, .guide: EmptyView()
      }
    }.padding(22).frame(width: 480).fixedSize(horizontal: false, vertical: true).onAppear {
      focused = true
    }
    .onExitCommand {
      if s.authStatus != nil { return }
      if mode == .settings { s.finishSetup() } else { dismiss() }
    }
  }
}
