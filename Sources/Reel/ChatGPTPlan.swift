import Foundation
import Security

struct PlanModel: Codable, Identifiable, Equatable {
  let slug: String, display_name: String, visibility: String
  var id: String { slug }
  static let astra = "gpt-6.3-astra"
  static func list(_ data: Data) throws -> [PlanModel] {
    struct Catalog: Decodable { let models: [PlanModel] }
    let result = try JSONDecoder().decode(Catalog.self, from: data).models.filter {
      $0.visibility == "list" && !$0.slug.isEmpty
    }
    guard !result.isEmpty else {
      throw Problem(
        "No models are available to Reel on this account. Check your plan and permissions in ChatGPT.")
    }
    return result
  }
}

struct PlanAccount: Codable {
  struct Tokens: Codable {
    let access: String, refresh: String?, idToken: String, scope: String
    let expiry: Date
  }
  let client: String, subject: String, email: String?
  var tokens: Tokens?
  var models = [PlanModel]()
  var selection: String?
  var selected: PlanModel? { models.first { $0.slug == selection } }
  mutating func updateModels(_ items: [PlanModel]) {
    models = items
    if selected == nil { selection = items.first { $0.slug == PlanModel.astra }?.slug }
  }
}

enum PlanVault {
  static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "studio.reel.editor.chatgpt.v1",
    kSecAttrAccount as String: "OpenAI",
  ]
  static let failure = Problem(
    "Reel can’t access your account in Keychain. Check your Keychain permissions.")
  static func load() throws -> PlanAccount? {
    var q = query
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else { throw failure }
    return try JSONDecoder().decode(PlanAccount.self, from: data)
  }
  static func save(_ account: PlanAccount) throws {
    let value: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(account)]
    let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
    if status == errSecItemNotFound {
      var q = query.merging(value) { _, v in v }
      q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw failure }
    } else if status != errSecSuccess {
      throw failure
    }
  }
}

enum ServiceError: LocalizedError {
  case signIn, limit, model, denied
  var errorDescription: String? {
    switch self {
    case .signIn: return "Your session expired. Reconnect ChatGPT to continue."
    case .limit:
      return "You’ve reached a usage limit. Check your ChatGPT plan or try again later."
    case .model:
      return
        "This model is unavailable for this account or request. Refresh the list and choose another model."
    case .denied:
      return
        "Reel doesn’t have permission to use your plan. Check your eligibility and allow access in ChatGPT."
    }
  }
}

final class OpenAITransport: NSObject, URLSessionTaskDelegate {
  static let shared = URLSession(
    configuration: .ephemeral, delegate: OpenAITransport(), delegateQueue: nil)
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
  static func check(_ response: URLResponse, plan: Bool) throws {
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    if code == 200 { return }
    if plan {
      switch code {
      case 401: throw ServiceError.signIn
      case 403: throw ServiceError.denied
      case 404: throw ServiceError.model
      case 429: throw ServiceError.limit
      default:
        throw Problem(
          "ChatGPT couldn’t process your request (\(code)). Your draft is still here.")
      }
    }
    throw Problem(
      "The OpenAI API returned \(code). Check your key, model and API limits.")
  }
}

struct PlanService {
  struct Response: Decodable {
    let access_token: String, refresh_token: String?, id_token: String?, expires_in: Double,
      scope: String?
    func credentials(previous: PlanAccount.Tokens? = nil) throws -> PlanAccount.Tokens {
      guard let granted = scope ?? previous?.scope,
        granted.split(separator: " ").contains(Substring(LoginAttempt.permission))
      else { throw ServiceError.denied }
      guard let id = id_token ?? previous?.idToken, !access_token.isEmpty, expires_in > 0 else {
        throw ServiceError.signIn
      }
      return PlanAccount.Tokens(
        access: access_token, refresh: refresh_token ?? previous?.refresh, idToken: id,
        scope: granted, expiry: Date().addingTimeInterval(expires_in))
    }
  }
  var session = OpenAITransport.shared
  static func post(_ action: String, _ values: [String: String]) -> URLRequest {
    var r = URLRequest(
      url: URL(string: LoginAttempt.issuer + "/api/accounts/oauth/" + action)!, timeoutInterval: 25)
    r.httpMethod = "POST"
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    r.httpBody = Data(LoginAttempt.form(values).utf8)
    return r
  }
  func exchange(_ values: [String: String]) async throws -> Response {
    let (data, response) = try await session.data(for: Self.post("token", values))
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      if body?["error"] as? String == "invalid_grant" { throw ServiceError.signIn }
      throw Problem(
        "ChatGPT couldn’t authorize this connection. Check your account and try again.")
    }
    return try JSONDecoder().decode(Response.self, from: data)
  }
  func login(attempt: LoginAttempt, grant: LoginAttempt.Grant, previous: PlanAccount?) async throws
    -> PlanAccount
  {
    let result = try await exchange([
      "grant_type": "authorization_code", "code": grant.code, "client_id": grant.client,
      "redirect_uri": grant.redirect, "resource": LoginAttempt.resource,
      "code_verifier": attempt.verifier,
    ])
    let creds = try result.credentials()
    let (data, response) = try await session.data(
      from: URL(string: LoginAttempt.issuer + "/.well-known/jwks.json")!)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ServiceError.signIn }
    let identity = try Identity.verify(
      creds.idToken, client: grant.client, nonce: attempt.nonce,
      keys: JSONDecoder().decode(Identity.Keys.self, from: data))
    if let previous {
      guard identity.subject == previous.subject, grant.client == previous.client else {
        throw Problem("You selected a different account. Choose “Use another account” to connect it.")
      }
    }
    return PlanAccount(
      client: grant.client, subject: identity.subject, email: identity.email, tokens: creds,
      selection: previous?.selection)
  }
  func refresh(_ old: PlanAccount.Tokens, client: String) async throws -> PlanAccount.Tokens {
    guard let token = old.refresh else { throw ServiceError.signIn }
    let response = try await exchange([
      "grant_type": "refresh_token", "refresh_token": token,
      "client_id": client, "resource": LoginAttempt.resource,
    ])
    return try response.credentials(previous: old)
  }
  func models(_ token: String) async throws -> [PlanModel] {
    var r = URLRequest(url: URL(string: LoginAttempt.resource + "/models")!, timeoutInterval: 25)
    r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    let (data, response) = try await session.data(for: r)
    try OpenAITransport.check(response, plan: true)
    return try PlanModel.list(data)
  }
  func revoke(_ account: PlanAccount) async -> Bool {
    guard let refresh = account.tokens?.refresh else { return true }
    var request = Self.post(
      "revoke", ["token": refresh, "client_id": account.client, "token_type_hint": "refresh_token"])
    request.timeoutInterval = 6
    for attempt in 0...1 {
      if attempt > 0 { try? await Task.sleep(for: .milliseconds(800)) }
      if let (_, r) = try? await session.data(for: request), let response = r as? HTTPURLResponse {
        if response.statusCode == 200 { return true }
        if response.statusCode < 500 { return false }
      }
    }
    return false
  }
}
