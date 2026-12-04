import Dispatch
import Foundation
import Testing

@testable import QualithmPlatform

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@Suite(.timeLimit(.minutes(1)))
struct EventStreamTests {
  static let teamID = "tm_01JAYQ4T7Z9K3M5N8P2R6S0V1W"
  static let deviceID = "dvc_01JAYQ4T7Z9K3M5N8P2R6S0V1W"
  static let automationID = "aut_01JAYQ4T7Z9K3M5N8P2R6S0V1W"
  static let runID = "run_01JAYQ4T7Z9K3M5N8P2R6S0V1W"
  static let sentAt = #"{"sentAt":"2026-12-04T01:02:03.000Z"}"#
  static let time = Date(timeIntervalSince1970: 1_796_346_123)

  static let open =
    "event: sse:open\ndata: {\"ok\":true,\"sentAt\":\"2026-12-04T01:02:03.000Z\"}\n\n"
  static let close = "event: sse:close\ndata: \(sentAt)\n\n"

  static func run(status: String) -> String {
    #"{"id":"\#(runID)","automationId":"\#(automationID)","triggerType":"manual","status":"\#(status)","steps":[],"lastError":null,"triggeredAt":"2026-12-04T01:02:03.000Z","executedAt":null}"#
  }

  static func sharedRun(status: String) -> String {
    #"{"automationId":"\#(automationID)","status":"\#(status)","triggeredAt":"2026-12-04T01:02:03.000Z","executedAt":null}"#
  }

  /// A client whose streams play `script`, failing after `idleTimeout` of silence.
  func client(_ script: Script, idleTimeout: Duration = .seconds(5)) throws -> PlatformClient {
    var platform = try PlatformClient(
      token: "qm_tok_test", baseURL: script.baseURL, environment: [:])
    platform.streamOptions.idleTimeout = idleTimeout
    platform.streamOptions.makeSessionConfiguration = {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [ScriptedProtocol.self]
      return configuration
    }
    return platform
  }

  func collect<Kind>(_ stream: EventStream<Kind>) async throws(PlatformError) -> [StreamEvent<Kind>]
  {
    var events: [StreamEvent<Kind>] = []
    for try await event in stream {
      events.append(event)
    }
    return events
  }

  func failure<Kind>(_ stream: EventStream<Kind>) async -> PlatformError? {
    do {
      _ = try await collect(stream)
    } catch {
      return error
    }
    return nil
  }

  @Test func readsEveryTeamEvent() async throws {
    let body = [
      "id: 1\n" + Self.open,
      "id: 2\nevent: sse:gap\ndata: \(Self.sentAt)\n\n",
      "id: 3\nevent: sse:heartbeat\ndata: \(Self.sentAt)\n\n",
      "id: 4\nevent: sse:keepalive\ndata: \(Self.sentAt)\n\n",
      "id: 5\nevent: sse:rotate\ndata: {\"sentAt\":\"2026-12-04T01:02:03.000Z\",\"closeInMs\":30000}\n\n",
      "id: 6\nevent: device.state\ndata: {\"deviceId\":\"\(Self.deviceID)\",\"online\":true,"
        + "\"scopeId\":\"scp_01JAYQ4T7Z9K3M5N8P2R6S0V1W\",\"lastSeenAt\":\"2026-12-04T01:02:03.000Z\","
        + "\"metrics\":{\"temperature\":21.5}}\n\n",
      "id: 7\nevent: device.state\ndata: {\"deviceId\":\"\(Self.deviceID)\",\"online\":false}\n\n",
      "id: 8\nevent: automation.run\ndata: \(Self.run(status: "succeeded"))\n\n",
      "id: 9\nevent: sse:future\ndata: {\"new\":true}\n\n",
      "id: 10\nevent: sse:error\ndata: {\"status\":401,\"message\":\"token revoked\",\"code\":\"unauthorized\"}\n\n",
      "id: 11\n" + Self.close,
    ].joined()
    let script = Script(body: body)

    let events = try await collect(try client(script).streamEvents(teamId: Self.teamID))

    #expect(events.map(\.id) == (1...11).map { String($0) })
    let kinds = events.map(\.kind)
    #expect(kinds[0] == .open(StreamOpen(ok: true, sentAt: Self.time)))
    #expect(kinds[1] == .gap(StreamGap(sentAt: Self.time)))
    #expect(kinds[2] == .heartbeat(StreamHeartbeat(sentAt: Self.time)))
    #expect(kinds[3] == .keepalive(StreamKeepalive(sentAt: Self.time)))
    #expect(kinds[4] == .rotate(StreamRotate(sentAt: Self.time, closeInMs: 30000)))
    #expect(
      kinds[5]
        == .deviceState(
          DeviceStateChange(
            deviceId: Self.deviceID, online: true, scopeId: "scp_01JAYQ4T7Z9K3M5N8P2R6S0V1W",
            lastSeenAt: Self.time, metrics: ["temperature": 21.5])))
    #expect(kinds[6] == .deviceState(DeviceStateChange(deviceId: Self.deviceID, online: false)))
    if case .deviceState(let offline) = kinds[6] {
      #expect(offline.scopeId == nil)
      #expect(offline.lastSeenAt == nil)
      #expect(offline.metrics == nil)
    }
    guard case .automationRun(let run) = kinds[7] else {
      Issue.record("expected automation.run, got \(kinds[7])")
      return
    }
    #expect(run.id == Self.runID)
    #expect(run.status == .succeeded)
    #expect(kinds[8] == .unknown(name: "sse:future", data: #"{"new":true}"#))
    guard case .error(let error) = kinds[9] else {
      Issue.record("expected sse:error, got \(kinds[9])")
      return
    }
    #expect(error.errorCode == .unauthorized)
    #expect(error.status == 401)
    #expect(kinds[10] == .close(StreamClose(sentAt: Self.time)))
  }

  @Test func readsEverySharedDashboardEvent() async throws {
    let body = [
      "id: 1\n" + Self.open,
      "id: 2\nevent: sse:gap\ndata: \(Self.sentAt)\n\n",
      "id: 3\nevent: sse:heartbeat\ndata: \(Self.sentAt)\n\n",
      "id: 4\nevent: sse:keepalive\ndata: \(Self.sentAt)\n\n",
      "id: 5\nevent: sse:rotate\ndata: {\"closeInMs\":1}\n\n",
      "id: 6\nevent: device.state\ndata: {\"deviceId\":\"\(Self.deviceID)\",\"online\":true,"
        + "\"lastSeenAt\":\"2026-12-04T01:02:03.000Z\",\"metrics\":{\"temperature\":21.5}}\n\n",
      "id: 7\nevent: device.state\ndata: {\"deviceId\":\"\(Self.deviceID)\",\"online\":false}\n\n",
      "id: 8\nevent: automation.run\ndata: \(Self.sharedRun(status: "failed"))\n\n",
      "id: 9\nevent: sse:error\ndata: {\"status\":404,\"message\":\"link revoked\",\"code\":\"not_found\"}\n\n",
      "id: 10\n" + Self.close,
    ].joined()
    let script = Script(body: body)

    let events = try await collect(
      try client(script).streamSharedDashboardEvents(shareToken: "shr_secret"))

    #expect(events.map(\.id) == (1...10).map { String($0) })
    #expect(
      events.map(\.kind) == [
        .open(StreamOpen(ok: true, sentAt: Self.time)),
        .gap(StreamGap(sentAt: Self.time)),
        .heartbeat(StreamHeartbeat(sentAt: Self.time)),
        .keepalive(StreamKeepalive(sentAt: Self.time)),
        .unknown(name: "sse:rotate", data: #"{"closeInMs":1}"#),
        .deviceState(
          SharedDeviceStateChange(
            deviceId: Self.deviceID, online: true, lastSeenAt: Self.time,
            metrics: ["temperature": 21.5])),
        .deviceState(SharedDeviceStateChange(deviceId: Self.deviceID, online: false)),
        .automationRun(
          SharedAutomationRunChange(
            automationId: Self.automationID, status: .failed, triggeredAt: Self.time,
            executedAt: nil)),
        .error(StreamError(status: 404, message: "link revoked", code: "not_found")),
        .close(StreamClose(sentAt: Self.time)),
      ])
    if case .deviceState(let offline) = events[6].kind {
      #expect(offline.lastSeenAt == nil)
      #expect(offline.metrics == nil)
    }
  }

  @Test func sendsTheTeamRequestWithTheAPIToken() async throws {
    let script = Script(body: Self.open + Self.close)

    _ = try await collect(try client(script).streamEvents(teamId: "tm/../x"))

    let request = try #require(script.requests.first)
    #expect(request.httpMethod == "GET")
    #expect(request.url?.absoluteString == "\(script.baseURL)/v1/teams/tm%2F..%2Fx/events")
    #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    #expect(request.value(forHTTPHeaderField: "Cache-Control") == "no-cache")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer qm_tok_test")
    #expect(request.value(forHTTPHeaderField: "Last-Event-ID") == nil)
  }

  @Test func sendsTheShareTokenInsteadOfTheAPIToken() async throws {
    let script = Script(body: Self.open + Self.close)
    let platform = try client(script)

    _ = try await collect(platform.streamSharedDashboardEvents(shareToken: "shr_secret"))

    let request = try #require(script.requests.first)
    #expect(request.url?.absoluteString == "\(script.baseURL)/v1/shared/dashboard/events")
    #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    #expect(request.value(forHTTPHeaderField: "Cache-Control") == "no-cache")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Share shr_secret")
    let headers = request.allHTTPHeaderFields ?? [:]
    #expect(!headers.values.contains { $0.contains("qm_tok_test") })
    // The share token stays on its own request.
    #expect(platform.configuration.customHeaders == ["Authorization": "Bearer qm_tok_test"])
  }

  @Test func keepsTheShareTokenOffLaterRequests() async throws {
    let script = Script(body: Self.open + Self.close)
    let platform = try client(script)

    _ = try await collect(platform.streamSharedDashboardEvents(shareToken: "shr_secret"))
    _ = try await collect(platform.streamEvents(teamId: Self.teamID))

    #expect(script.requests.count == 2)
    #expect(script.requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer qm_tok_test")
  }

  @Test(arguments: [
    (401, #"{"message":"api token invalid","code":"unauthorized"}"#, PlatformErrorCode.unauthorized)
  ])
  func throwsTheTeamStreamsErrorResponse(
    status: Int, body: String, code: PlatformErrorCode
  )
    async throws
  {
    let script = Script([
      .respond(status: status, contentType: "application/json"), .send(Data(body.utf8)), .finish,
    ])

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    #expect(error == .api(status: 401, code: .unauthorized, message: "api token invalid"))
  }

  @Test(arguments: [
    (401, #"{"message":"share link invalid","code":"unauthorized"}"#),
    (404, #"{"message":"dashboard not found","code":"not_found"}"#),
  ])
  func throwsTheSharedStreamsErrorResponse(status: Int, body: String) async throws {
    let script = Script([
      .respond(status: status, contentType: "application/json"), .send(Data(body.utf8)), .finish,
    ])

    let error = await failure(try client(script).streamSharedDashboardEvents(shareToken: "shr_x"))

    let expected =
      status == 401
      ? PlatformError.api(status: 401, code: .unauthorized, message: "share link invalid")
      : PlatformError.api(status: 404, code: .notFound, message: "dashboard not found")
    #expect(error == expected)
  }

  @Test func namesTheStatusWhenTheErrorBodyIsNotAnEnvelope() async throws {
    let script = Script([.respond(status: 503, contentType: "text/html"), .finish])

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    #expect(error == .api(status: 503, code: .unknown, message: "request failed with status 503"))
  }

  @Test func refusesAResponseThatIsNotAnEventStream() async throws {
    let script = Script([
      .respond(status: 200, contentType: "application/json; charset=utf-8"),
      .send(Data("{}".utf8)), .finish,
    ])

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    #expect(error == .transport(message: "event stream answered with application/json"))
  }

  @Test func refusesAResponseWithNoContentType() async throws {
    let script = Script([.respond(status: 200, contentType: nil), .finish])

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    #expect(error == .transport(message: "event stream answered with no content type"))
  }

  @Test func acceptsAContentTypeWithParameters() async throws {
    let script = Script([
      .respond(status: 200, contentType: "Text/Event-Stream; charset=utf-8"),
      .send(Data((Self.open + Self.close).utf8)), .finish,
    ])

    let events = try await collect(try client(script).streamEvents(teamId: Self.teamID))

    #expect(events.count == 2)
  }

  @Test func refusesAResponseThatIsNotHTTP() async throws {
    let script = Script([.respondWithoutHTTP, .finish])

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    #expect(error == .transport(message: "event stream got no http response"))
  }

  @Test func failsOnDataThatDoesNotDecode() async throws {
    let script = Script(body: "event: sse:open\ndata: {\"ok\":\"yes\"}\n\n" + Self.close)

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    #expect(error == .transport(message: "event sse:open doesn't decode"))
  }

  @Test func failsAStreamThatEndsBeforeClose() async throws {
    let script = Script(body: Self.open + "event: sse:heartbeat\ndata: \(Self.sentAt)")
    let stream = try client(script).streamEvents(teamId: Self.teamID)
    var events: [StreamEvent<TeamEvent>] = []

    do {
      for try await event in stream {
        events.append(event)
      }
      Issue.record("expected the stream to fail")
    } catch {
      #expect(error == .transport(message: "event stream ended before sse:close"))
    }
    // The heartbeat never dispatched, so it's dropped.
    #expect(events.map(\.kind) == [.open(StreamOpen(ok: true, sentAt: Self.time))])
  }

  @Test func failsAConnectionThatDrops() async throws {
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(Self.open.utf8)),
      .fail(URLError(.networkConnectionLost)),
    ])

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    guard case .transport(let message) = error else {
      Issue.record("expected a transport error, got \(String(describing: error))")
      return
    }
    #expect(message.hasPrefix("event stream failed: "))
  }

  @Test func endsAfterClose() async throws {
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"),
      .send(Data((Self.open + Self.close + Self.open).utf8)),
    ])
    let stream = try client(script).streamEvents(teamId: Self.teamID)
    var iterator = stream.makeAsyncIterator()

    #expect(try await iterator.next()?.kind == .open(StreamOpen(ok: true, sentAt: Self.time)))
    #expect(try await iterator.next()?.kind == .close(StreamClose(sentAt: Self.time)))
    #expect(try await iterator.next() == nil)
    #expect(try await iterator.next() == nil)
    #expect(await script.waitUntilStopped())
  }

  @Test func failsALineOverTheLimit() async throws {
    let line = Data(
      repeating: UInt8(ascii: "a"), count: ServerSentEventParser.defaultMaxLineBytes + 1)
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data("data: ".utf8)),
      .send(line),
    ])

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    #expect(error == .transport(message: "event stream line exceeds 1048576 bytes"))
  }

  @Test func decodesAnUnknownStatusToTheFallback() async throws {
    let team = Script(
      body: "event: automation.run\ndata: \(Self.run(status: "paused"))\n\n" + Self.close)
    let shared = Script(
      body: "event: automation.run\ndata: \(Self.sharedRun(status: "paused"))\n\n" + Self.close)

    let teamEvents = try await collect(try client(team).streamEvents(teamId: Self.teamID))
    let sharedEvents = try await collect(
      try client(shared).streamSharedDashboardEvents(shareToken: "shr_x"))

    guard case .automationRun(let run) = teamEvents.first?.kind,
      case .automationRun(let change) = sharedEvents.first?.kind
    else {
      Issue.record("expected automation.run events")
      return
    }
    #expect(run.status == .unknownDefaultOpenApi)
    #expect(change.status == .unknownDefaultOpenApi)
  }

  @Test func deliversACarriageReturnFrameBeforeTheNextChunk() async throws {
    let gate = DispatchSemaphore(value: 0)
    let open = "event: sse:open\rdata: {\"ok\":true,\"sentAt\":\"2026-12-04T01:02:03.000Z\"}\r\r"
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(open.utf8)),
      .wait(gate, timeout: .seconds(3)), .send(Data(("\n" + Self.close).utf8)), .finish,
    ])
    var iterator = try client(script).streamEvents(teamId: Self.teamID).makeAsyncIterator()

    let first = try await iterator.next()
    // The gate step hasn't finished, so the frame came without the next chunk.
    let playedBeforeGate = script.stepsPlayed
    gate.signal()
    let second = try await iterator.next()

    #expect(first?.kind == .open(StreamOpen(ok: true, sentAt: Self.time)))
    #expect(playedBeforeGate < 3)
    #expect(second?.kind == .close(StreamClose(sentAt: Self.time)))
  }

  @Test func failsWhenTheResponseNeverArrives() async throws {
    let script = Script([])

    let error = await failure(
      try client(script, idleTimeout: .milliseconds(200)).streamEvents(teamId: Self.teamID))

    #expect(error == .transport(message: "event stream idle for 0.2s"))
    #expect(await script.waitUntilStopped())
  }

  @Test func failsWhenTheStreamGoesSilent() async throws {
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(Self.open.utf8)),
    ])
    let stream = try client(script, idleTimeout: .milliseconds(200))
      .streamEvents(teamId: Self.teamID)
    var events = 0

    do {
      for try await _ in stream {
        events += 1
      }
      Issue.record("expected the stream to fail")
    } catch {
      #expect(error == .transport(message: "event stream idle for 0.2s"))
    }
    #expect(events == 1)
  }

  @Test func endsQuietlyWhenTheReadingTaskIsCancelled() async throws {
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(Self.open.utf8)),
    ])
    let stream = try client(script).streamEvents(teamId: Self.teamID)
    let (received, signal) = AsyncStream.makeStream(of: Void.self)

    let reading = Task { () async throws -> Int in
      var count = 0
      for try await _ in stream {
        count += 1
        signal.yield()
      }
      return count
    }
    var signals = received.makeAsyncIterator()
    _ = await signals.next()
    reading.cancel()

    #expect(try await reading.value == 1)
    #expect(await script.waitUntilStopped())
  }

  @Test func stopsTheRequestWhenTheLoopIsLeft() async throws {
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(Self.open.utf8)),
    ])

    for try await event in try client(script).streamEvents(teamId: Self.teamID) {
      #expect(event.kind == .open(StreamOpen(ok: true, sentAt: Self.time)))
      break
    }

    #expect(await script.waitUntilStopped())
  }

  @Test func sendsNothingUntilIterated() async throws {
    let script = Script(body: Self.open + Self.close)

    _ = try client(script).streamEvents(teamId: Self.teamID).makeAsyncIterator()
    try await Task.sleep(for: .milliseconds(50))

    #expect(script.requests.isEmpty)
  }

  @Test func failsOnABaseURLThatDoesNotParse() async throws {
    var platform = try PlatformClient(
      token: "qm_tok_test", baseURL: "http://[::1", environment: [:])
    platform.streamOptions.idleTimeout = .seconds(1)

    let error = await failure(platform.streamEvents(teamId: Self.teamID))

    #expect(error == .transport(message: "event stream url is not valid"))
  }

  /// A client whose streams connect to `server` over a real socket.
  func client(_ server: LocalServer, idleTimeout: Duration = .seconds(5)) throws -> PlatformClient {
    var platform = try PlatformClient(
      token: "qm_tok_test", baseURL: server.baseURL, environment: [:])
    platform.streamOptions.idleTimeout = idleTimeout
    return platform
  }

  /// Polls `condition` for at most two seconds.
  func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 where !condition() {
      try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
  }

  @Test func failsAReaderThatFallsBehind() async throws {
    let comments = Data((": " + String(repeating: "x", count: (40 << 10) - 3) + "\n").utf8)
    let gate = DispatchSemaphore(value: 0)
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(Self.open.utf8)),
      .wait(gate, timeout: .seconds(3)), .send(comments), .send(comments),
      .send(Data(Self.close.utf8)),
    ])
    var platform = try client(script)
    platform.streamOptions.maxBufferedBytes = 64 << 10
    var iterator = platform.streamEvents(teamId: Self.teamID).makeAsyncIterator()

    #expect(try await iterator.next()?.kind == .open(StreamOpen(ok: true, sentAt: Self.time)))
    gate.signal()
    // Hold off reading until the comments have failed the stream.
    #expect(await eventually { script.stopped })

    await #expect(throws: PlatformError.transport(message: "event stream consumer fell behind")) {
      _ = try await iterator.next()
    }
    #expect(try await iterator.next() == nil)
  }

  @Test func refusesARedirect() async throws {
    let elsewhere = try LocalServer { $0.close() }
    defer { elsewhere.stop() }
    let target = elsewhere.baseURL
    let server = try LocalServer { connection in
      connection.write(
        "HTTP/1.1 302 Found\r\nLocation: \(target)/v1/teams/x/events\r\nContent-Length: 0\r\n\r\n")
      connection.close()
    }
    defer { server.stop() }

    let error = await failure(try client(server).streamEvents(teamId: Self.teamID))

    #expect(error == .api(status: 302, code: .unknown, message: "request failed with status 302"))
    #expect(server.connections.first?.head.contains("Authorization: Bearer qm_tok_test") == true)
    #expect(elsewhere.connections.isEmpty)
  }

  @Test func readsARealConnection() async throws {
    let gate = DispatchSemaphore(value: 0)
    let timedOut = Flag()
    let server = try LocalServer { connection in
      connection.write("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\n")
      connection.write(
        "event: sse:open\rdata: {\"ok\":true,\"sentAt\":\"2026-12-04T01:02:03.000Z\"}\r\r")
      // The reader opens the gate on the first event: a timeout means it waited for these bytes.
      if gate.wait(timeout: .now() + .seconds(3)) == .timedOut {
        timedOut.set()
      }
      connection.write("\n" + Self.close)
      connection.close()
    }
    defer { server.stop() }
    var iterator = try client(server).streamEvents(teamId: Self.teamID).makeAsyncIterator()

    let first = try await iterator.next()
    gate.signal()

    #expect(first?.kind == .open(StreamOpen(ok: true, sentAt: Self.time)))
    #expect(try await iterator.next()?.kind == .close(StreamClose(sentAt: Self.time)))
    let request = try #require(server.connections.first?.head)
    #expect(request.hasPrefix("GET /v1/teams/\(Self.teamID)/events HTTP/1.1\r\n"))
    #expect(!timedOut.isSet)
  }

  @Test func releasesTheConnectionAfterClose() async throws {
    let script = Script(body: Self.open + Self.close)
    weak var connection: EventStreamConnection?
    do {
      var iterator = try client(script).streamEvents(teamId: Self.teamID).makeAsyncIterator()
      connection = iterator.reader.connection
      while try await iterator.next() != nil {}
    }
    #expect(await eventually { connection == nil })
  }

  @Test func releasesTheConnectionWhenLeftEarly() async throws {
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(Self.open.utf8)),
    ])
    weak var connection: EventStreamConnection?
    do {
      var iterator = try client(script).streamEvents(teamId: Self.teamID).makeAsyncIterator()
      connection = iterator.reader.connection
      _ = try await iterator.next()
    }
    #expect(await eventually { connection == nil })
    #expect(await script.waitUntilStopped())
  }

  @Test func releasesTheConnectionWhenCancelled() async throws {
    let script = Script([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(Self.open.utf8)),
    ])
    let stream = try client(script).streamEvents(teamId: Self.teamID)
    let held = WeakConnection()
    let (received, signal) = AsyncStream.makeStream(of: Void.self)

    let reading = Task { () async throws -> Int in
      var iterator = stream.makeAsyncIterator()
      held.set(iterator.reader.connection)
      var count = 0
      while try await iterator.next() != nil {
        count += 1
        signal.yield()
      }
      return count
    }
    var signals = received.makeAsyncIterator()
    _ = await signals.next()
    reading.cancel()

    #expect(try await reading.value == 1)
    #expect(await eventually { held.connection == nil })
  }

  @Test func endsQuietlyWhenCancelledWhileReadingAnErrorResponse() async throws {
    let script = Script([
      .respond(status: 401, contentType: "application/json"), .send(Data("{".utf8)),
    ])
    let stream = try client(script).streamEvents(teamId: Self.teamID)
    let held = WeakConnection()

    let reading = Task { () async throws -> Int in
      var iterator = stream.makeAsyncIterator()
      held.set(iterator.reader.connection)
      var count = 0
      while try await iterator.next() != nil {
        count += 1
      }
      return count
    }
    // Only the error response's drain takes body bytes, so once it has taken the one sent, it's
    // waiting for more.
    #expect(await eventually { held.connection?.takenBytes == 1 })
    reading.cancel()

    #expect(try await reading.value == 0)
  }

  @Test func readsAtMost64KiBOfAnErrorResponse() async throws {
    let padding = String(repeating: "a", count: 70 << 10)
    let body = #"{"padding":"\#(padding)","message":"boom","code":"internal_error"}"#
    let script = Script([
      .respond(status: 500, contentType: "application/json"), .send(Data(body.utf8)), .finish,
    ])

    let error = await failure(try client(script).streamEvents(teamId: Self.teamID))

    #expect(error == .api(status: 500, code: .unknown, message: "request failed with status 500"))
  }

  @Test func refusesAShareTokenWithALineBreak() async throws {
    let script = Script(body: Self.open + Self.close)
    let platform = try client(script)

    for token in ["shr_a\r\nX-Evil: 1", "shr_a\nb", "shr_a\rb"] {
      let error = await failure(platform.streamSharedDashboardEvents(shareToken: token))
      #expect(error == .transport(message: "share token is not valid"))
    }
    #expect(script.requests.isEmpty)
  }

  @Test func sendsNothingWhenAlreadyCancelled() async throws {
    let script = Script(body: Self.open + Self.close)
    let stream = try client(script).streamEvents(teamId: Self.teamID)

    let reading = Task { () async throws -> Int in
      withUnsafeCurrentTask { $0?.cancel() }
      return try await collect(stream).count
    }

    #expect(try await reading.value == 0)
    #expect(script.requests.isEmpty)
  }

  @Test func describesTheIdleTimeout() {
    #expect(EventStreamOptions().idleTimeoutDescription == "45s")
    #expect(EventStreamOptions().idleTimeoutSeconds == 45)
  }

  @Test func readsAnErrorEventsCode() {
    #expect(StreamError(status: 401, message: "", code: "unauthorized").errorCode == .unauthorized)
    #expect(StreamError(status: 500, message: "", code: "brand_new").errorCode == .unknown)
  }
}

/// Holds a connection weakly, across tasks.
// @unchecked Sendable: `value` is guarded by `lock`.
final class WeakConnection: @unchecked Sendable {
  private let lock = NSLock()
  private weak var value: EventStreamConnection?

  func set(_ connection: EventStreamConnection?) { lock.withLock { value = connection } }
  var connection: EventStreamConnection? { lock.withLock { value } }
}

/// A flag set from another thread.
// @unchecked Sendable: `value` is guarded by `lock`.
final class Flag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false

  func set() { lock.withLock { value = true } }
  var isSet: Bool { lock.withLock { value } }
}
