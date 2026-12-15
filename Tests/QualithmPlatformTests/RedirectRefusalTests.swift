import Foundation
import QualithmPlatform
import Testing

struct RedirectRefusalTests {
  /// A server that answers every request with a redirect to `target`.
  func redirecting(to target: String) throws -> LocalServer {
    try LocalServer { connection in
      connection.write(
        "HTTP/1.1 302 Found\r\nLocation: \(target)/healthz\r\nContent-Length: 0\r\n\r\n")
      connection.close()
    }
  }

  func call(_ platform: PlatformClient) async -> PlatformError? {
    do {
      _ = try await platform.call { try await HealthAPI.getHealthz(apiConfiguration: $0) }
      return nil
    } catch {
      return error
    }
  }

  @Test(arguments: [false, true])
  func refusesARedirectToAnotherHost(passingTheGeneratedFactory: Bool) async throws {
    let elsewhere = try LocalServer { connection in
      connection.write("HTTP/1.1 200 OK\r\nContent-Length: 15\r\n\r\n{\"status\":\"ok\"}")
      connection.close()
    }
    defer { elsewhere.stop() }
    let server = try redirecting(to: "http://localhost:\(elsewhere.port)")
    defer { server.stop() }
    let platform =
      passingTheGeneratedFactory
      ? try PlatformClient(
        token: "qm_tok_test", baseURL: server.baseURL, environment: [:],
        requestBuilderFactory: URLSessionRequestBuilderFactory())
      : try PlatformClient(token: "qm_tok_test", baseURL: server.baseURL, environment: [:])

    let error = await call(platform)

    #expect(error == .api(status: 302, code: .unknown, message: "request failed with status 302"))
    #expect(server.connections.first?.head.contains("Authorization: Bearer qm_tok_test") == true)
    #expect(elsewhere.connections.allSatisfy { !$0.head.contains("qm_tok_test") })
    #expect(elsewhere.connections.isEmpty)
  }

  @Test func refusesARedirectForACallWithNoResponseBody() async throws {
    let elsewhere = try LocalServer { $0.close() }
    defer { elsewhere.stop() }
    let server = try redirecting(to: "http://localhost:\(elsewhere.port)")
    defer { server.stop() }
    let platform = try PlatformClient(
      token: "qm_tok_test", baseURL: server.baseURL, environment: [:])

    await #expect(
      throws: PlatformError.api(
        status: 302, code: .unknown, message: "request failed with status 302")
    ) {
      try await platform.call {
        try await DevicesAPI.deleteDevice(teamId: "tm_1", deviceId: "dev_1", apiConfiguration: $0)
      }
    }
    #expect(elsewhere.connections.isEmpty)
  }

  @Test func refusesARedirectOnTheSameHost() async throws {
    let server = try redirecting(to: "")
    defer { server.stop() }
    let platform = try PlatformClient(
      token: "qm_tok_test", baseURL: server.baseURL, environment: [:])

    let error = await call(platform)

    #expect(error == .api(status: 302, code: .unknown, message: "request failed with status 302"))
    #expect(server.connections.count == 1)
  }
}
