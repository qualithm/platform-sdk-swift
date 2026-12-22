import Foundation
import QualithmPlatform
import Testing

@Suite(.serialized)
struct PlatformClientTests {
  let teamID = "tm_01JAYQ4T7Z9K3M5N8P2R6S0V1W"
  let deviceID = "dev_01JAYQ4T7Z9K3M5N8P2R6S0V1W"

  func json(_ value: String) -> Data { Data(value.utf8) }

  func client(
    token: String? = "qm_tok_test", baseURL: String? = nil, environment: [String: String] = [:]
  )
    throws -> PlatformClient
  {
    stubSession = StubSession()
    return try PlatformClient(
      token: token, baseURL: baseURL, environment: environment, requestBuilderFactory: StubFactory()
    )
  }

  @Test func sendsTheTokenToTheProductionAPIByDefault() async throws {
    let platform = try client()
    stubSession.respond(StubAnswer(body: json(#"{"data":{"current":1,"items":[],"last":1}}"#)))

    let page = try await platform.call {
      try await DevicesAPI.listDevices(
        teamId: teamID, limit: 10, cursor: "c1", apiConfiguration: $0)
    }

    #expect(page.data.items.isEmpty)
    let request = try #require(stubSession.requests.first)
    let devices = "https://api.qualithm.com/v1/teams/\(teamID)/devices"
    #expect(
      request.url?.absoluteString.caseInsensitiveCompare("\(devices)?limit=10&cursor=c1")
        == .orderedSame
        || request.url?.absoluteString.caseInsensitiveCompare("\(devices)?cursor=c1&limit=10")
          == .orderedSame
    )
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer qm_tok_test")
  }

  @Test func readsTheTokenAndBaseURLFromTheEnvironment() async throws {
    let platform = try client(
      token: nil,
      environment: [
        "QUALITHM_API_TOKEN": "qm_tok_env", "QUALITHM_API_URL": "https://api.dev.qualithm.com/",
      ])
    stubSession.respond(StubAnswer(body: json(#"{"status":"ok"}"#)))

    _ = try await platform.call { try await HealthAPI.getHealthz(apiConfiguration: $0) }

    let request = try #require(stubSession.requests.first)
    #expect(request.url?.absoluteString == "https://api.dev.qualithm.com/healthz")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer qm_tok_env")
  }

  @Test func prefersArgumentsOverTheEnvironment() async throws {
    let platform = try client(
      token: "qm_tok_arg", baseURL: "http://localhost:3000",
      environment: ["QUALITHM_API_TOKEN": "qm_tok_env", "QUALITHM_API_URL": "https://example.com"])
    stubSession.respond(StubAnswer(body: json(#"{"status":"ok"}"#)))

    _ = try await platform.call { try await HealthAPI.getHealthz(apiConfiguration: $0) }

    let request = try #require(stubSession.requests.first)
    #expect(request.url?.absoluteString == "http://localhost:3000/healthz")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer qm_tok_arg")
  }

  @Test func refusesToStartWithoutAToken() {
    #expect(throws: PlatformError.missingToken) {
      try PlatformClient(environment: ["QUALITHM_API_TOKEN": ""])
    }
    #expect(PlatformError.missingToken.code == .unauthorized)
    #expect(PlatformError.missingToken.status == 0)
    #expect(
      PlatformError.missingToken.message
        == "api token missing: pass token or set QUALITHM_API_TOKEN")
  }

  func failure(_ answer: StubAnswer) async throws -> PlatformError {
    let platform = try client()
    stubSession.respond(answer)
    do {
      _ = try await platform.call {
        try await DevicesAPI.getDevice(teamId: teamID, deviceId: deviceID, apiConfiguration: $0)
      }
    } catch {
      return error
    }
    Issue.record("expected the call to fail")
    return .transport(message: "")
  }

  @Test func carriesTheEnvelopesCodeMessageAndStatus() async throws {
    let error = try await failure(
      StubAnswer(status: 404, body: json(#"{"message":"device not found","code":"not_found"}"#)))
    #expect(error == .api(status: 404, code: .notFound, message: "device not found"))
    #expect(error.code == .notFound)
    #expect(error.status == 404)
    #expect(error.message == "device not found")
  }

  @Test func decodesAnUnknownCodeToTheFallback() async throws {
    let error = try await failure(
      StubAnswer(
        status: 422,
        body: json(#"{"message":"device limit reached","code":"device_limit_reached"}"#)))
    #expect(error.code == .unknown)
    #expect(error.message == "device limit reached")
  }

  @Test func decodesAKnownCode() async throws {
    let error = try await failure(
      StubAnswer(status: 409, body: json(#"{"message":"name taken","code":"name_taken"}"#)))
    #expect(error.code == .nameTaken)
  }

  @Test func knowsEveryCodeInTheSyncedSpec() throws {
    struct Spec: Decodable {
      struct Components: Decodable { let schemas: Schemas }
      struct Schemas: Decodable {
        let errorCode: ErrorCode
        enum CodingKeys: String, CodingKey { case errorCode = "ApiErrorCode" }
      }
      struct ErrorCode: Decodable {
        let codes: [String]
        enum CodingKeys: String, CodingKey { case codes = "x-extensible-enum" }
      }
      let components: Components
    }
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    let spec = try JSONDecoder().decode(
      Spec.self, from: Data(contentsOf: root.appending(path: "openapi.json")))
    let codes = spec.components.schemas.errorCode.codes
    #expect(!codes.isEmpty)
    #expect(codes.filter { PlatformErrorCode(code: $0) == .unknown } == [])
  }

  @Test func mapsWireCodes() {
    #expect(PlatformErrorCode(code: "idempotency_in_flight") == .idempotencyInFlight)
    #expect(PlatformErrorCode(code: "something_new") == .unknown)
  }

  @Test func namesTheStatusWhenTheBodyIsNotAnEnvelope() async throws {
    let error = try await failure(StubAnswer(status: 502, body: json("<html>bad gateway</html>")))
    #expect(
      error
        == .api(
          status: 502, code: .unknown, message: "request failed with status 502"))
  }

  @Test func wrapsARequestThatNeverGotAResponse() async throws {
    let error = try await failure(StubAnswer(error: URLError(.notConnectedToInternet)))
    guard case .transport(let message) = error else {
      Issue.record("expected a transport error, got \(error)")
      return
    }
    #expect(message.hasPrefix("request failed: "))
    #expect(error.status == 0)
    #expect(error.code == .unknown)
  }
}
