import Dispatch
import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// One step a ``Script`` plays back to a stream request.
enum ScriptStep: Sendable {
  /// Sends the response head.
  case respond(status: Int, contentType: String?)
  /// Sends a response that isn't HTTP.
  case respondWithoutHTTP
  /// Sends one body chunk.
  case send(Data)
  /// Waits, at most `timeout`, for the test to open `gate`.
  case wait(DispatchSemaphore, timeout: DispatchTimeInterval)
  /// Ends the body.
  case finish
  /// Fails the request.
  case fail(URLError)
}

/// A request's answer, played back step by step, with what the request sent and when it stopped.
/// Steps after the last one never come, so a script without `.finish` leaves the stream open.
// @unchecked Sendable: every mutable property is guarded by `lock`.
final class Script: @unchecked Sendable {
  let host = "s\(UUID().uuidString.prefix(8).lowercased()).test"
  let steps: [ScriptStep]
  private let lock = NSLock()
  private var recorded: [URLRequest] = []
  private var stoppedCount = 0
  private var played = 0

  init(_ steps: [ScriptStep]) {
    self.steps = steps
    ScriptRegistry.shared.add(self)
  }

  /// A stream that answers 200 `text/event-stream` with `body`, then ends.
  convenience init(body: String) {
    self.init([
      .respond(status: 200, contentType: "text/event-stream"), .send(Data(body.utf8)), .finish,
    ])
  }

  var baseURL: String { "https://\(host)" }
  var requests: [URLRequest] { lock.withLock { recorded } }
  var stopped: Bool { lock.withLock { stoppedCount > 0 } }
  /// How many steps have been played.
  var stepsPlayed: Int { lock.withLock { played } }

  func record(_ request: URLRequest) { lock.withLock { recorded.append(request) } }
  func recordStop() { lock.withLock { stoppedCount += 1 } }
  func recordStep() { lock.withLock { played += 1 } }

  /// Waits, at most two seconds, until the request has stopped.
  func waitUntilStopped() async -> Bool {
    for _ in 0..<200 where !stopped {
      try? await Task.sleep(for: .milliseconds(10))
    }
    return stopped
  }
}

/// Every live script, by host.
final class ScriptRegistry: @unchecked Sendable {
  // @unchecked Sendable: `scripts` is guarded by `lock`.
  static let shared = ScriptRegistry()
  private let lock = NSLock()
  private var scripts: [String: Script] = [:]

  func add(_ script: Script) { lock.withLock { scripts[script.host] = script } }
  func script(for host: String?) -> Script? { lock.withLock { host.flatMap { scripts[$0] } } }
}

/// Answers each request from the ``Script`` registered for its host, through the session's own
/// data delegate, so chunks arrive one at a time as a real connection's would.
final class ScriptedProtocol: URLProtocol {
  private let lock = NSLock()
  private var stopped = false

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let request = self.request
    guard let script = ScriptRegistry.shared.script(for: request.url?.host) else {
      client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
      return
    }
    script.record(request)
    let player = Player(protocol: self)
    DispatchQueue.global().async { player.protocol.play(script, request: request) }
  }

  override func stopLoading() {
    lock.withLock { stopped = true }
    ScriptRegistry.shared.script(for: request.url?.host)?.recordStop()
  }

  private var isStopped: Bool { lock.withLock { stopped } }

  fileprivate func play(_ script: Script, request: URLRequest) {
    let url = request.url ?? URL(fileURLWithPath: "/")
    for step in script.steps {
      guard !isStopped else { return }
      switch step {
      case .respond(let status, let contentType):
        let response = HTTPURLResponse(
          url: url, statusCode: status, httpVersion: "HTTP/1.1",
          headerFields: contentType.map { ["Content-Type": $0] } ?? [:])
        if let response {
          client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
      case .respondWithoutHTTP:
        let response = URLResponse(
          url: url, mimeType: "text/event-stream", expectedContentLength: -1,
          textEncodingName: nil)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      case .send(let data):
        client?.urlProtocol(self, didLoad: data)
      case .wait(let gate, let timeout):
        _ = gate.wait(timeout: .now() + timeout)
      case .finish:
        client?.urlProtocolDidFinishLoading(self)
      case .fail(let error):
        client?.urlProtocol(self, didFailWithError: error)
      }
      script.recordStep()
    }
  }
}

/// Carries a ``ScriptedProtocol`` to the queue that plays its script.
// @unchecked Sendable: the protocol's own mutable state, `stopped`, is guarded by its lock, and its
// client accepts calls from any thread.
private struct Player: @unchecked Sendable {
  let `protocol`: ScriptedProtocol
}
