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
        "Press A to mark an area. Attach one or more notes and send them together in chat. Connect ChatGPT to use your eligible plan."
      )
      step(
        "eye", "Choose what to share",
        "In the editor, AI can inspect individual frames, selected notes and timeline details. It never receives the full video or audio."
      )
      step(
        "arrow.up.right", "Continue in ChatGPT",
        "“Continue in ChatGPT” prepares the video with audio and opens a new chat on your Mac. Try asking for a website, then return to Reel."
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
