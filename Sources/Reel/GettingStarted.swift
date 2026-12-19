import SwiftUI

struct GettingStarted: View {
  @EnvironmentObject var s: Studio
  @AppStorage("reelGuideSeen") var seen = false
  let embedded: Bool

  func step(_ symbol: String, _ title: String, _ detail: String) -> some View {
    HStack(alignment: .top, spacing: 15) {
      Image(systemName: symbol).font(.system(size: 18)).frame(width: 26, height: 24)
        .foregroundStyle(accent)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.system(size: 15, weight: .semibold))
        Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  func close() {
    seen = true
    if !embedded { s.sheet = nil }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 21) {
      HStack(spacing: 12) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
        Text(embedded ? "Your first video in Reel" : "How Reel Works").font(
          .title.weight(.semibold))
      }.padding(.bottom, 5)
      step(
        "film", "Start with a video",
        "Drag in your files or try the sample. Trim clips on the timeline and switch between versions using the version menu."
      )
      step(
        "pencil.tip", "Point to what you want to change",
        "Draw a box on a frame or drag across the timeline ruler to mark a range. Send right away or Save to collect notes."
      )
      step(
        "eye", "Choose what to share",
        "Codex works with a copy of the full project. Use + to add files or folders. Turn Codex off for built-in edits with selected notes and frames."
      )
      step(
        "arrow.up.right", "Open in Codex",
        "Continue the same chat on desktop. Review new tracks in Reel before applying them."
      )
      Text(
        BlenderLayer.installed
          ? "Blender is available for 3D layers."
          : "Blender is optional. Install it in Applications to create 3D layers."
      )
      .font(.callout).foregroundStyle(.secondary)
      HStack {
        if embedded {
          Button("Skip") { close() }.buttonStyle(.plain).foregroundStyle(.secondary)
          Spacer()
          Button("Try Sample") {
            close()
            s.showSample()
          }
          Button("New Project…") {
            close()
            s.chooseFiles(new: true)
          }.buttonStyle(.borderedProminent)
        } else {
          Spacer()
          Button("Got it") { close() }.keyboardShortcut(.defaultAction)
        }
      }.controlSize(.large)
    }.frame(width: 480).fixedSize(horizontal: false, vertical: true).padding(24)
      .onExitCommand { close() }
  }
}
