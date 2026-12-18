import CryptoKit
import Security
import XCTest

@testable import Reel

final class PlanTests: XCTestCase {
  func testRegistrationAndReturn() throws {
    let login = LoginAttempt(host: "urn:uuid:" + UUID().uuidString, previous: nil)
    let auth = login.authorization(redirect: "http://127.0.0.1:4141/auth/callback")
    let items = Dictionary(
      uniqueKeysWithValues: URLComponents(url: auth, resolvingAgainstBaseURL: false)!.queryItems!
        .map { ($0.name, $0.value!) })
    XCTAssertEqual(items["client_id"], "dynamic_agent_client")
    XCTAssertEqual(items["agent_name_hint"], "Reel")
    XCTAssertEqual(
      items["code_challenge"], Data(SHA256.hash(data: Data(login.verifier.utf8))).url64)
    XCTAssertEqual(
      items["scope"],
      "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
    let path = "/auth/callback?state=" + login.state + "&code=abc"
    XCTAssertThrowsError(try login.callback(path, port: 4141))
    XCTAssertThrowsError(try login.callback(path + "&client_id=dynamic_agent_client", port: 4141))
    XCTAssertNil(try login.callback("/auth/callback?state=bad&code=x&client_id=test", port: 4141))
    XCTAssertNil(try login.callback(path + "&state=extra&client_id=c", port: 4141))
    XCTAssertThrowsError(
      try login.callback("/auth/callback?state=" + login.state + "&error=access_denied", port: 4141)
    )
    let existing = LoginAttempt(host: login.host, previous: "saved")
    let again = "/auth/callback?state=" + existing.state + "&code=test"
    XCTAssertEqual(try existing.callback(again, port: 1234)?.client, "saved")
    XCTAssertThrowsError(try existing.callback(again + "&client_id=other", port: 1234))
  }
  @MainActor func testRealLoopback() async throws {
    let attempt = LoginAttempt(host: "urn:uuid:" + UUID().uuidString, previous: nil)
    let task = Task {
      try await attempt.obtainGrant { url in
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        let redirect = query.first { $0.name == "redirect_uri" }!.value!
        let state = query.first { $0.name == "state" }!.value!
        XCTAssertTrue(redirect.hasPrefix("http://127.0.0.1:"))
        Task {
          _ = try? await URLSession.shared.data(
            from: URL(string: redirect + "?code=example&client_id=oaiapp_mock&state=" + state)!)
        }
        return true
      }
    }
    let timer = Task {
      try await Task.sleep(for: .seconds(5))
      task.cancel()
    }
    defer { timer.cancel() }
    let result = try await task.value
    XCTAssertEqual(result.client, "oaiapp_mock")
    XCTAssertEqual(result.code, "example")
  }
  func testPlanAccessAndRefresh() throws {
    let resp = PlanService.Response(
      access_token: "test", refresh_token: "rt", id_token: "x", expires_in: 3600,
      scope: "openid email")
    XCTAssertThrowsError(try resp.credentials())
    let old = try PlanService.Response(
      access_token: "test", refresh_token: "old", id_token: "id", expires_in: 3600,
      scope: LoginAttempt.scope
    ).credentials()
    let fresh = try PlanService.Response(
      access_token: "new", refresh_token: "rotated", id_token: nil, expires_in: 3600, scope: nil
    ).credentials(previous: old)
    XCTAssertEqual(fresh.refresh, "rotated")
    XCTAssertEqual(fresh.scope, old.scope)
    XCTAssertThrowsError(try resp.credentials(previous: old))
    let request = PlanService.post("token", ["code": "a+?&/#", "client_id": "test"])
    XCTAssertEqual(
      String(decoding: request.httpBody!, as: UTF8.self), "client_id=test&code=a%2B%3F%26%2F%23")
  }

  func testSignatureAndIdentity() throws {
    let key = try XCTUnwrap(
      SecKeyCreateRandomKey(
        [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
    let pub = try XCTUnwrap(SecKeyCopyPublicKey(key))
    let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(pub, nil) as Data?)
    let jwk = Identity.JWK(
      kid: "signing", kty: "RSA", n: der.dropFirst(9).prefix(256).url64, e: "AQAB", alg: "RS256",
      use: "sig")
    let keys = Identity.Keys(keys: [jwk])
    let header = Data(#"{"alg":"RS256","kid":"signing"}"#.utf8).url64
    func token(
      issuer: String = LoginAttempt.issuer, expiry: Double = Date().timeIntervalSince1970 + 600
    ) throws -> String {
      let claims: [String: Any] = [
        "iss": issuer, "nonce": "nonce", "aud": "client", "sub": "account", "exp": expiry,
      ]
      let unsigned = header + "." + (try JSONSerialization.data(withJSONObject: claims)).url64
      let sig = try XCTUnwrap(
        SecKeyCreateSignature(
          key, .rsaSignatureMessagePKCS1v15SHA256, Data(unsigned.utf8) as CFData, nil) as Data?)
      return unsigned + "." + sig.url64
    }
    let jwt = try token()
    XCTAssertEqual(
      try Identity.verify(jwt, client: "client", nonce: "nonce", keys: keys).subject, "account")
    XCTAssertThrowsError(
      try Identity.verify(jwt + "AAAA", client: "client", nonce: "nonce", keys: keys))
    XCTAssertThrowsError(try Identity.verify(jwt, client: "client", nonce: "different", keys: keys))
    XCTAssertThrowsError(try Identity.verify(jwt, client: "other", nonce: "nonce", keys: keys))
    XCTAssertThrowsError(
      try Identity.verify(token(expiry: 0), client: "client", nonce: "nonce", keys: keys))
    XCTAssertThrowsError(
      try Identity.verify(
        token(issuer: "https://example.org"), client: "client", nonce: "nonce", keys: keys))
  }

  func testModelChoice() throws {
    var user = PlanAccount(client: "x", subject: "y", email: nil, tokens: nil)
    let list = try PlanModel.list(
      Data(
        #"{"models":[{"slug":"other","display_name":"Other","visibility":"list"},{"slug":"gpt-6.3-astra","display_name":"Astra","visibility":"hide"}]}"#
          .utf8))
    user.updateModels(list)
    XCTAssertEqual(list.count, 1)
    XCTAssertNil(user.selected)
    user.updateModels(
      list + [PlanModel(slug: PlanModel.astra, display_name: "Astra", visibility: "list")])
    XCTAssertEqual(user.selected?.slug, PlanModel.astra)
  }
  func testStream() throws {
    var reader = ResponseStream()
    XCTAssertNil(try reader.feed("event: response.output_text.delta"))
    XCTAssertNil(
      try reader.feed(
        #"data: {"type":"response.output_text.delta","delta":"{\"reply\":\"Listo\",\"actions\":[{\"kind\":\"mute\",\"a\":0,\"b\":0,\"target\":4}]}"}"#
      ))
    XCTAssertNil(try reader.feed(""))
    XCTAssertNil(
      try reader.feed(#"data: {"type":"response.completed","response":{"status":"completed"}}"#))
    let suggestion = try XCTUnwrap(reader.feed(""))
    let result = try suggestion.result(from: ReelTests.fixture, at: 0.1)
    XCTAssertEqual(result.clips.map(\.muted), [false, true])
    _ = try reader.feed(
      #"data: {"type":"response.failed","response":{"error":{"code":"rate_limit_exceeded"}}}"#)
    XCTAssertThrowsError(try reader.feed(""))
  }
  func testNotesRequest() async throws {
    var cut = ReelTests.fixture
    let movie = try await Movie.assemble(cut)
    cut.notes.append(Note(at: cut.notes[1].at, text: "otra marca"))
    let connection = AIConnection(token: "fake", model: PlanModel.astra, plan: true)
    let r = try await Assistant.makeRequest(
      connection: connection, prompt: "Cambios", cut: cut, notes: Array(cut.notes.dropFirst()),
      at: 0, movie: movie, frames: true, history: [])
    let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: r.httpBody!) as? [String: Any])
    XCTAssertEqual(body["model"] as? String, PlanModel.astra)
    XCTAssertEqual(body["store"] as? Bool, false)
    XCTAssertEqual(body["stream"] as? Bool, true)
    let payload = String(decoding: r.httpBody!, as: UTF8.self)
    XCTAssertTrue(payload.contains("Tabla"))
    XCTAssertTrue(payload.contains("otra marca"))
    XCTAssertFalse(payload.contains("Título"))
    XCTAssertFalse(payload.contains("/Users/"))
    XCTAssertEqual(payload.components(separatedBy: "input_image").count, 2)
  }
  @MainActor func testNoFallbackAndDraftSurvives() async throws {
    let studio = Studio(restore: false)
    let c = ReelTests.fixture
    studio.project = Project(name: "Prueba", cuts: [c])
    studio.movie = try await Movie.assemble(c)
    studio.command = "corta aquí"
    studio.excludedNotes = [c.notes[0].id]
    studio.submit()
    XCTAssertEqual(studio.command, "corta aquí")
    XCTAssertEqual(studio.sheet, .settings)
    XCTAssertNil(studio.operation)
    XCTAssertNil(studio.proposal)
    XCTAssertEqual(studio.selectedNotes, [c.notes[1]])
    studio.finishSetup()
    XCTAssertEqual(studio.cut, c)
    studio.command = ""
    studio.submit()
    XCTAssertTrue(studio.command.isEmpty)
    XCTAssertTrue(studio.hasMessage)
    XCTAssertEqual(studio.sheet, .settings)
    XCTAssertFalse(studio.usingKey)
  }
}

extension PlanTests {
  func testBoundedSceneResponse() throws {
    let json =
      ##"{"reply":"Propuesta de escena","actions":[],"object3D":[{"shape":"sphere","center":[0,0,0],"radii":[1,1,1],"color":"#FFC329"}]}"##
    let scene = try Assistant.decode(json)
    try SceneRender.validate(XCTUnwrap(scene.object3D))
    let bad = try Assistant.decode(json.replacingOccurrences(of: "[1,1,1]", with: "[1000000,1,1]"))
    XCTAssertThrowsError(try SceneRender.validate(XCTUnwrap(bad.object3D)))
    XCTAssertThrowsError(
      try Assistant.decode(json.replacingOccurrences(of: "sphere", with: "script")))
    XCTAssertNil(SceneRender.source(ReelTests.fixture))
    var before = ReelTests.fixture
    before.clips[0].parts = scene.object3D
    before.clips[0].sceneVersion = 2
    let roundtrip = try JSONDecoder().decode(Cut.self, from: JSONEncoder().encode(before))
    XCTAssertEqual(roundtrip, before)
  }
  @MainActor func testCancelLogin() async {
    let login = LoginAttempt(host: "urn:uuid:" + UUID().uuidString, previous: nil)
    let task = Task { try await login.obtainGrant { _ in true } }
    try? await Task.sleep(for: .milliseconds(80))
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("No debe existir una autorización")
    } catch { XCTAssertTrue(error is CancellationError) }
  }
}
