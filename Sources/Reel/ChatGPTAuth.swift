import AppKit
import CryptoKit
import Network
import Security

extension Data {
  var url64: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  init?(url64: String) {
    let base = url64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
      of: "_", with: "/")
    self.init(base64Encoded: base + String(repeating: "=", count: (4 - base.count % 4) % 4))
  }
}

struct LoginAttempt {
  static let issuer = "https://auth.openai.com"
  static let resource = "https://api.openai.com/v1"
  static let initial = "dynamic_agent_client"
  static let permission = "chatgpt.tokens.use.direct"
  static let scope = "openid profile email offline_access resource.invoke " + permission
  static func random() -> String {
    SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).url64 }
  }
  let host: String
  let previous: String?
  let state = random(), nonce = random(), verifier = random()

  static func form(_ fields: [String: String]) -> String {
    let safe = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    return fields.sorted { $0.key < $1.key }.map { key, value in
      key + "=" + (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
    }.joined(separator: "&")
  }
  func authorization(redirect: String) -> URL {
    var values = [
      "response_type": "code", "client_id": previous ?? Self.initial,
      "ext_agent_host_id": host, "redirect_uri": redirect, "state": state, "nonce": nonce,
      "resource": Self.resource, "scope": Self.scope, "code_challenge_method": "S256",
      "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).url64,
    ]
    if previous == nil { values["agent_name_hint"] = "Reel" }
    return URL(string: Self.issuer + "/api/accounts/authorize?" + Self.form(values))!
  }

  struct Grant {
    let code: String
    let client: String
    let redirect: String
  }
  func callback(_ target: String, port: UInt16) throws -> Grant? {
    guard target.hasPrefix("/auth/callback?"), let u = URLComponents(string: target),
      u.path == "/auth/callback", u.host == nil, u.fragment == nil
    else { return nil }
    var params = [String: String]()
    for item in u.queryItems ?? [] {
      guard params[item.name] == nil else { return nil }
      params[item.name] = item.value ?? ""
    }
    guard params["state"] == state else { return nil }
    if params["error"] != nil {
      throw Problem(
        "Your plan wasn’t authorized. Try again with an eligible account.")
    }
    guard let code = params["code"], !code.isEmpty, let client = params["client_id"] ?? previous,
      !client.isEmpty, client != Self.initial, previous == nil || previous == client
    else {
      throw Problem("ChatGPT couldn’t register Reel. Reconnect your account.")
    }
    return Grant(code: code, client: client, redirect: "http://127.0.0.1:\(port)/auth/callback")
  }

  @MainActor
  func obtainGrant(open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) async throws
    -> Grant
  {
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: params)
    let (events, channel) = AsyncThrowingStream<Grant, Error>.makeStream()
    let queue = DispatchQueue(label: "studio.reel.login")
    let deadline = Task {
      try await Task.sleep(for: .seconds(300))
      channel.finish(
        throwing: Problem("Sign-in timed out. Connect ChatGPT again."))
    }
    defer {
      deadline.cancel()
      listener.cancel()
      channel.finish()
    }
    listener.stateUpdateHandler = { status in
      switch status {
      case .ready:
        guard let port = listener.port?.rawValue else {
          channel.finish(throwing: Problem("Couldn’t open the connection on this Mac."))
          return
        }
        let url = authorization(redirect: "http://127.0.0.1:\(port)/auth/callback")
        Task { @MainActor in
          if !Task.isCancelled && !open(url) {
            channel.finish(throwing: Problem("Couldn’t open the browser."))
          }
        }
      case .failed: channel.finish(throwing: Problem("Couldn’t connect to ChatGPT."))
      default: break
      }
    }
    listener.newConnectionHandler = { [weak listener] connection in
      guard let port = listener?.port?.rawValue else {
        connection.cancel()
        return
      }
      connection.start(queue: queue)
      queue.asyncAfter(deadline: .now() + 6) { connection.cancel() }
      @Sendable func receive(_ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) {
          chunk, _, complete, error in
          let data = buffer + (chunk ?? Data())
          guard error == nil, data.count <= 32768 else {
            connection.cancel()
            return
          }
          guard data.range(of: Data("\r\n\r\n".utf8)) != nil else {
            if complete { connection.cancel() } else { receive(data) }
            return
          }
          let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
          let request = lines[0].split(separator: " ")
          let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }.map {
            $0.dropFirst(5).trimmingCharacters(in: .whitespaces)
          }
          var grant: Grant?
          var failure: Error?
          if request.count == 3, request[0] == "GET", hosts == ["127.0.0.1:\(port)"] {
            do { grant = try callback(String(request[1]), port: port) } catch { failure = error }
          }
          let ok = grant != nil
          let message =
            ok
            ? "Return to Reel to finish connecting your account."
            : "Invalid or canceled request. Return to Reel."
          let html =
            "<meta charset=utf-8><title>Reel</title><body style='background:#181818;color:white;font:18px system-ui;padding:12vh 10vw'><h2>Reel</h2>\(message)</body>"
          let response =
            "HTTP/1.1 \(ok ? "200 OK":"400 Bad Request")\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n"
            + html
          connection.send(
            content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() }
          )
          if let grant {
            channel.yield(grant)
            channel.finish()
          }
          if let failure { channel.finish(throwing: failure) }
        }
      }
      receive(Data())
    }
    listener.start(queue: queue)
    for try await grant in events {
      try Task.checkCancellation()
      return grant
    }
    throw CancellationError()
  }
}

struct Identity {
  struct JWK: Decodable {
    let kid: String, kty: String, n: String?, e: String?, alg: String?, use: String?
    // SecKey accepts an RSA public key encoded as a PKCS#1 ASN.1 sequence.
    private func der(_ tag: UInt8, _ data: Data) -> Data {
      let count = data.count
      let length: [UInt8] =
        count < 128
        ? [UInt8(count)]
        : (count < 256 ? [129, UInt8(count)] : [130, UInt8(count >> 8), UInt8(count & 255)])
      return Data([tag] + length) + data
    }
    func publicKey() -> SecKey? {
      guard kty == "RSA", alg == nil || alg == "RS256", use == nil || use == "sig",
        let n, let e, let modulus = Data(url64: n), let exponent = Data(url64: e),
        (256...1024).contains(modulus.count), (1...8).contains(exponent.count)
      else { return nil }
      func integer(_ d: Data) -> Data { der(2, (d.first! >= 128 ? Data([0]) : Data()) + d) }
      let attrs =
        [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        as CFDictionary
      return SecKeyCreateWithData(
        der(48, integer(modulus) + integer(exponent)) as CFData, attrs, nil)
    }
  }
  struct Keys: Decodable { let keys: [JWK] }
  let subject: String
  let email: String?
  static func verify(_ jwt: String, client: String, nonce: String, keys: Keys) throws -> Self {
    let invalid = Problem(
      "Reel couldn’t verify your ChatGPT identity. Reconnect your account.")
    let parts = jwt.components(separatedBy: ".")
    guard parts.count == 3, let header = Data(url64: parts[0]), let payload = Data(url64: parts[1]),
      let signature = Data(url64: parts[2]),
      let meta = try? JSONSerialization.jsonObject(with: header) as? [String: Any],
      meta["alg"] as? String == "RS256", let keyID = meta["kid"] as? String,
      let key = keys.keys.first(where: { $0.kid == keyID })?.publicKey(),
      SecKeyVerifySignature(
        key, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0] + "." + parts[1]).utf8) as CFData,
        signature as CFData, nil),
      let body = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
      body["iss"] as? String == LoginAttempt.issuer,
      body["nonce"] as? String == nonce,
      let exp = body["exp"] as? Double, exp > Date().timeIntervalSince1970,
      let subject = body["sub"] as? String, !subject.isEmpty
    else { throw invalid }
    let aud = body["aud"] as? [String] ?? [body["aud"] as? String ?? ""]
    guard aud.contains(client),
      (aud.count == 1 && body["azp"] == nil) || body["azp"] as? String == client
    else { throw invalid }
    return Identity(subject: subject, email: body["email"] as? String)
  }
}
