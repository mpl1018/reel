import AVFoundation
import SwiftUI

struct ExportOptions: Equatable {
  var resolution = 0
  var fps = 0
  var mov = false
  var hevc = false
  var suffix: String { mov ? ".mov" : ".mp4" }
  static func fit(_ source: CGSize, limit: Double) -> CGSize {
    let factor = min(limit / max(source.width, source.height), 1)
    return CGSize(
      width: max(2, floor(source.width * factor / 2) * 2),
      height: max(2, floor(source.height * factor / 2) * 2))
  }
  func size(for source: CGSize) -> CGSize {
    if resolution == 0 { return Self.fit(source, limit: 3840) }
    let factor = Double(resolution) / min(source.width, source.height)
    return Self.fit(
      CGSize(width: source.width * factor, height: source.height * factor), limit: 3840)
  }
}

struct ExportSettings: View {
  @EnvironmentObject var s: Studio
  @Environment(\.dismiss) var dismiss
  @State var image: CGImage?
  var body: some View {
    let source = s.movie?.sourceSize ?? CGSize(width: 1920, height: 1080)
    let size = s.exportOptions.size(for: source)
    VStack(alignment: .leading, spacing: 18) {
      Text("Export Video").font(.title2.bold())
      HStack(alignment: .top, spacing: 24) {
        VStack(alignment: .leading, spacing: 8) {
          ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
          }.frame(width: 205, height: 128).clipShape(.rect(cornerRadius: 8))
          Text(s.project?.name ?? "").lineLimit(1).fontWeight(.medium)
          Text(verbatim: "\(Int(size.width)) × \(Int(size.height))  ·  \(clock(s.duration))")
            .foregroundStyle(
              .secondary
            ).font(.caption)
        }.frame(width: 205, alignment: .leading)
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 13) {
          GridRow {
            Text("Resolution")
            Picker("Resolution", selection: $s.exportOptions.resolution) {
              Text(max(source.width, source.height) > 3840 ? "Original up to 4K" : "Original").tag(
                0)
              ForEach([480, 720, 1080, 1440, 2160], id: \.self) { r in
                Text(r == 2160 ? "4K · 2160p" : "\(r)p").tag(r)
              }
            }
          }
          GridRow {
            Text("Format")
            Picker("Format", selection: $s.exportOptions.mov) {
              Text("MP4").tag(false)
              Text("MOV").tag(true)
            }
          }
          GridRow {
            Text("Frame rate")
            Picker("Frame rate", selection: $s.exportOptions.fps) {
              Text("Original · \(s.rate.formatted(.number.precision(.fractionLength(0...2)))) fps")
                .tag(0)
              ForEach([24, 25, 30, 50, 60], id: \.self) { Text("\($0) fps").tag($0) }
            }
          }
          GridRow {
            Text("Codec")
            Picker("Codec", selection: $s.exportOptions.hevc) {
              Text("H.264").tag(false)
              Text("HEVC").tag(true)
            }
          }
        }.labelsHidden().frame(width: 269)
      }
      if size.width > source.width || size.height > source.height {
        Text("Upscaling increases the dimensions without adding detail.").font(.caption)
          .foregroundStyle(.secondary)
      }
      Divider()
      HStack {
        Text("Choose a name and location in the next step.").font(.caption).foregroundStyle(
          .secondary)
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Continue…") {
          s.pendingExport = s.exportOptions
          dismiss()
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).task { image = try? await s.movie?.image(at: s.time, width: 480) }
  }
}
