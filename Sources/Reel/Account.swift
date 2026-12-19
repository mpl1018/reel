import AppKit
import SwiftUI

extension Studio {
  static let usageURL = URL(string: "https://chatgpt.com/settings/usage")!

  func authenticate(_ title: String, work: @escaping () async throws -> Void) {
    guard authTask == nil, !busy else { return }
    authStatus = title
    connectionError = nil
    authTask = Task {
      defer {
        authTask = nil
        authStatus = nil
      }
      do { try await work() } catch {
        if !Task.isCancelled {
          if case ServiceError.signIn = error { retryLogin = true }
          connectionError = error.localizedDescription
        }
      }
    }
  }

  private func storeAccount(_ profile: PlanAccount) throws {
    try PlanVault.save(profile)
    account = profile
    UserDefaults.standard.set(true, forKey: "reelPlanSaved")
  }
  func connect(other: Bool = false) {
    guard !usingKey else { return }
    let old = other ? nil : account
    authenticate("Finish signing in with your browser…") { [self] in
      let defaults = UserDefaults.standard
      let host =
        defaults.string(forKey: "reelHostID") ?? "urn:uuid:" + UUID().uuidString.lowercased()
      defaults.set(host, forKey: "reelHostID")
      let attempt = LoginAttempt(host: host, previous: old?.client)
      let grant = try await attempt.obtainGrant()
      NSApp.activate(ignoringOtherApps: true)
      authStatus = "Verifying your account…"
      let profile = try await plans.login(attempt: attempt, grant: grant, previous: old)
      try Task.checkCancellation()
      try storeAccount(profile)
      history = []
      retryLogin = false
      welcome = !defaults.bool(forKey: "reelPlanWelcome")
      authStatus = "Loading models for your plan…"
      try await fetchModels()
    }
  }
  func finishSetup() {
    if welcome { UserDefaults.standard.set(true, forKey: "reelPlanWelcome") }
    welcome = false
    connectionError = nil
    sheet = nil
    if !command.isEmpty && project != nil { focusInput.toggle() }
  }
  func saveSelection(_ model: String) {
    guard var profile = account, profile.models.contains(where: { $0.slug == model }) else {
      return
    }
    profile.selection = model
    do {
      try storeAccount(profile)
      connectionError = nil
    } catch { connectionError = error.localizedDescription }
  }
  func fetchModels() async throws {
    let token = try await planToken()
    let list = try await plans.models(token)
    try Task.checkCancellation()
    guard var profile = account else { throw ServiceError.signIn }
    profile.updateModels(list)
    try storeAccount(profile)
  }
  private func planToken() async throws -> String {
    guard var profile = account, let tokens = profile.tokens else { throw ServiceError.signIn }
    if tokens.expiry.timeIntervalSinceNow > 90 { return tokens.access }
    let renewed = try await plans.refresh(tokens, client: profile.client)
    profile.tokens = renewed
    try storeAccount(profile)
    return renewed.access
  }
  func connection() async throws -> AIConnection {
    if usingKey { return AIConnection(token: key, model: PlanModel.astra, plan: false) }
    guard let model = account?.selected else { throw ServiceError.model }
    return AIConnection(token: try await planToken(), model: model.slug, plan: true)
  }
  func disconnect() {
    guard var old = account else { return }
    authenticate("Signing out…") { [self] in
      let revoked = await plans.revoke(old)
      old.tokens = nil
      old.models = []
      old.selection = nil
      account = old
      history = []
      retryLogin = false
      includeFrames = false
      welcome = false
      try storeAccount(old)
      if !revoked {
        connectionError =
          "Signed out on this Mac. We couldn’t confirm that ChatGPT revoked access. Check your connected apps in ChatGPT."
      }
    }
  }
}

struct ConnectionView: View {
  @EnvironmentObject var s: Studio
  @State var advanced = false
  @State var secret = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        Text(s.ready ? "AI connection" : "Connect ChatGPT").font(.title2.weight(.semibold))
        Spacer()
        if s.authStatus == nil {
          Tool("xmark", "Close") { s.finishSetup() }
        }
      }
      if let message = s.connectionError {
        Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        if s.onPlan { Link("Manage usage in ChatGPT", destination: Studio.usageURL) }
      }
      if let status = s.authStatus {
        HStack {
          ProgressView().controlSize(.small)
          Text(status)
          Spacer()
          if !status.hasPrefix("Signing out") { Button("Cancel") { s.authTask?.cancel() } }
        }
      } else if s.usingKey {
        Text("GPT-6.3 Astra · OpenAI API").fontWeight(.semibold)
        Text("API usage is billed separately from ChatGPT. Reel keeps your key until you quit.")
          .foregroundStyle(.secondary)
        Button("Remove key and use ChatGPT") {
          s.key = ""
          s.history = []
          s.includeFrames = false
        }
      } else if let profile = s.account, s.onPlan && !s.retryLogin {
        Text(profile.email ?? "ChatGPT account").fontWeight(.medium)
        if s.welcome {
          Text(
            "You’re using your ChatGPT plan. Requests count toward your usage limits or available credits. You can manage usage in ChatGPT."
          )
        }
        if !profile.models.isEmpty {
          Picker(
            "Model",
            selection: Binding(get: { profile.selection ?? "" }, set: { s.saveSelection($0) })
          ) {
            if profile.selected == nil { Text("Choose a model").tag("") }
            ForEach(profile.models) { m in Text(m.display_name).tag(m.slug) }
          }
          if !profile.models.contains(where: { $0.slug == PlanModel.astra }) {
            Text(
              "GPT-6.3 Astra isn’t available on your account. Choose another model to continue."
            ).foregroundStyle(.secondary)
          }
        }
        HStack {
          Button("Refresh models") {
            s.authenticate("Loading models…") { try await s.fetchModels() }
          }
          Link("Manage usage", destination: Studio.usageURL)
          Spacer()
          Button("Sign out") { s.disconnect() }
        }
      } else {
        Text(
          "Use your ChatGPT plan to request edits and send several notes together."
        ).font(.system(size: 14))
        Text(
          "Available to eligible Plus and Pro accounts. No API key required. Sign in to see your available models."
        ).foregroundStyle(.secondary)
        Button {
          s.connect()
        } label: {
          Text("Continue with ChatGPT").font(.system(size: 14, weight: .semibold)).foregroundStyle(
            .black
          )
          .frame(maxWidth: .infinity).frame(height: 40).background(
            .white, in: .rect(cornerRadius: 10))
        }.buttonStyle(.plain)
        if s.onPlan {
          Button("Sign out") { s.disconnect() }
        } else {
          if s.account != nil { Button("Use another account") { s.connect(other: true) } }
          DisclosureGroup("Advanced options", isExpanded: $advanced) {
            VStack(alignment: .leading, spacing: 9) {
              Text(
                "OpenAI API · Billed separately from ChatGPT. Your key stays in memory only."
              )
              SecureField("API key", text: $secret).textFieldStyle(.roundedBorder)
              Button("Use paid API") {
                s.key = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                s.history = []
                s.finishSetup()
              }.disabled(secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(.top, 8)
          }.foregroundStyle(.secondary)
        }
      }
      if s.authStatus == nil {
        Divider()
        if s.ready {
          Text(
            "With Codex off, Reel sends your message, timing information, selected notes, attachments and up to four previous messages. The AI can inspect up to 12 frames and the code for generated layers. To review an animation, it receives frames of the result. Each message can use up to four requests. Attached videos contribute up to six frames each. Audio stays on your Mac."
          ).font(.callout).foregroundStyle(.secondary)
          HStack {
            Spacer()
            Button(s.welcome ? "Got it" : "Done") { s.finishSetup() }.keyboardShortcut(
              .defaultAction)
          }
        } else {
          Text(
            "You can watch the video and save notes without signing in. Connecting your account sends no project data."
          ).font(.callout).foregroundStyle(.secondary)
        }
      }
    }.fixedSize(horizontal: false, vertical: true).disabled(s.busy)
      .interactiveDismissDisabled(s.authStatus != nil)
  }
}
