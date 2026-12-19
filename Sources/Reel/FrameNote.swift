import SwiftUI

// Keep the editor at reading size even when the viewer is zoomed in.
struct FrameNoteLayout {
  var frame: CGRect

  init(rect: CGRect, video: CGSize, viewer: CGSize, zoom: CGFloat) {
    let w = video.width * zoom, h = video.height * zoom
    let box = CGRect(
      x: (viewer.width - w) / 2 + rect.minX * w,
      y: (viewer.height - h) / 2 + rect.minY * h,
      width: rect.width * w, height: rect.height * h)
    let gap: CGFloat = 10
    let width = min(352, max(0, viewer.width - 2 * gap))
    let height: CGFloat = 112
    var x = box.midX - width / 2
    var y = box.maxY + gap
    if y + height > viewer.height - gap {
      if box.minY >= height + gap * 2 {
        y = box.minY - height - gap
      } else if max(box.minX, viewer.width - box.maxX) >= width + gap * 2 {
        x = box.midX > viewer.width / 2 ? box.minX - width - gap : box.maxX + gap
        y = box.midY - height / 2
      } else if box.midY > viewer.height / 2 {
        y = gap
      }
    }
    frame = CGRect(
      x: max(gap, min(x, viewer.width - gap - width)),
      y: max(gap, min(y, viewer.height - gap - height)), width: width, height: height)
  }
}

struct FrameNote: View {
  @EnvironmentObject var s: Studio
  @FocusState private var focused: Bool
  let note: Note

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Label(clock(note.at), systemImage: "viewfinder")
          .font(.system(size: 11, weight: .medium, design: .monospaced))
          .foregroundStyle(accent)
        Spacer()
        Button { s.draft = nil } label: {
          Image(systemName: "xmark").frame(width: 18, height: 18)
        }.foregroundStyle(.secondary).accessibilityLabel("Cancel note")
      }
      TextField("What should happen here?", text: Binding(
        get: { s.draft?.text ?? "" }, set: { s.draft?.text = $0 }), axis: .vertical)
        .font(.system(size: 15)).textFieldStyle(.plain)
        .lineLimit(2, reservesSpace: true).focused($focused)
        .onSubmit { s.storeNote() }
        .onExitCommand { s.draft = nil }
        .task(id: note.id) {
          await Task.yield()
          focused = true
        }
      HStack(spacing: 10) {
        Spacer()
        Button("Save") { s.storeNote() }
          .padding(.horizontal, 6).help("Add this note to the message without sending")
        Button { s.sendNote() } label: {
          HStack(spacing: 5) {
            Text("Send")
            Image(systemName: "arrow.up").fontWeight(.bold)
          }.padding(.horizontal, 12).frame(height: 27)
            .foregroundStyle(bg).background(.white, in: Capsule())
        }.keyboardShortcut(.return, modifiers: .command)
          .help("Send this note with the current message and selected attachments")
      }.font(.system(size: 12, weight: .semibold))
        .disabled(note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    .buttonStyle(.plain).padding(.horizontal, 13).frame(height: 112)
    .background(Color(white: 0.105), in: .rect(cornerRadius: 13))
    .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.23)))
    .shadow(color: .black.opacity(0.46), radius: 11, y: 5)
    .onExitCommand { s.draft = nil }
  }
}
