import CoreGraphics
import Foundation

enum WorkPhase: String {
  case copying = "Preparing working copy"
  case agent = "Codex is editing"
  case preparing = "Preparing message"
  case requesting = "Waiting for the model"
  case generating = "Generating response"
  case writing = "Writing"
  case planning = "Receiving suggested edits"
  case checking = "Checking suggested edits"
  case inspecting = "Inspecting frames"
  case computing = "Computing animation"
  case drawing = "Drawing layer"
  case reviewing = "Reviewing the result with AI"
  case revising = "Adjusting animation"
  case rendering = "Rendering in Blender"
  case encoding = "Assembling video"
  case previewing = "Loading preview"
  case proposed = "Ready for review"
  case answered = "Response"
  case applied = "Edit applied"
  case discarded = "Edit discarded"
  case cancelled = "Request canceled"
  case failed = "Request interrupted"

  var running: Bool {
    switch self {
    case .proposed, .answered, .applied, .discarded, .cancelled, .failed: return false
    default: return true
    }
  }
}

enum WorkUpdate {
  case phase(WorkPhase)
  case text(String)
  case frames(Int, Int, CGImage?)
  case inspected([Double])
}
typealias Report = @MainActor @Sendable (WorkUpdate) -> Void

struct EditRequest: Identifiable {
  let id = UUID()
  let started = Date()
  let prompt: String
  let model: String
  let notes: [Note]
  let version: Int
  var files: [String] = []
  private(set) var steps: [WorkPhase] = [.preparing]
  private(set) var reply = ""
  private(set) var thumbnail: CGImage?
  private(set) var inspectedTimes = [Double]()
  var inspectionLabel: String {
    inspectedTimes.count == 1
      ? "1 timeline frame" : "\(inspectedTimes.count) timeline frames"
  }
  private(set) var rendered = 0
  private(set) var total = 0
  var error: String?
  var phase: WorkPhase { steps.last ?? .preparing }

  mutating func update(_ event: WorkUpdate) {
    switch event {
    case .phase(let next):
      if !next.running { thumbnail = nil }
      if phase != next { steps.append(next) }
    case .text(let value): reply = value
    case .inspected(let times): inspectedTimes = times
    case .frames(let count, let max, let image):
      if let image { thumbnail = image }
      rendered = count
      total = max
    }
  }
}
