import Dispatch
import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// One stream request, delivering its response and body chunks as they arrive. A data delegate
/// rather than `URLSession.bytes(for:)`, which Foundation on Linux lacks.
///
/// It fails with ``PlatformError/transport(message:)`` when nothing arrives for `idleTimeout`,
/// whether waiting for the response or for the next bytes, and refuses redirects, so the request's
/// `Authorization` header never reaches another URL.
///
/// A reader that falls more than `maxBufferedBytes` behind fails the stream rather than buffer
/// without limit. It doesn't suspend the task instead: Foundation on Linux ignores a suspend
/// mid-response, or delivers the body out of order after resuming.
// @unchecked Sendable: the mutable state is guarded by `lock`, and the continuation is thread-safe.
final class EventStreamConnection: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  /// One step of the response.
  enum Chunk: Sendable {
    case response(URLResponse)
    case data(Data)
  }

  /// The response and body chunks, in order; it ends with the body, or throws a
  /// ``PlatformError``.
  let chunks: AsyncThrowingStream<Chunk, any Error>

  private let request: URLRequest
  private let options: EventStreamOptions
  private let continuation: AsyncThrowingStream<Chunk, any Error>.Continuation
  private let timerQueue = DispatchQueue(label: "com.qualithm.platform.event-stream")
  private let lock = NSLock()
  private var session: URLSession?
  private var timer: (any DispatchSourceTimer)?
  private var buffered = 0
  private var taken = 0
  private var ended = false

  init(request: URLRequest, options: EventStreamOptions) {
    self.request = request
    self.options = options
    (chunks, continuation) = AsyncThrowingStream.makeStream(of: Chunk.self)
    super.init()
    continuation.onTermination = { [weak self] _ in self?.cancel() }
  }

  /// Sends the request.
  func start() {
    lock.withLock {
      guard !ended else { return }
      let configuration = options.makeSessionConfiguration()
      // Above the idle timeout, so this connection's own timer reports a silent stream.
      configuration.timeoutIntervalForRequest = options.idleTimeoutSeconds + 15
      let timer = DispatchSource.makeTimerSource(queue: timerQueue)
      timer.setEventHandler { [weak self] in self?.expire() }
      let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
      self.session = session
      self.timer = timer
      timer.schedule(deadline: .now() + options.idleTimeoutInterval)
      timer.activate()
      session.dataTask(with: request).resume()
    }
  }

  /// Records that the reader took `byteCount` bytes.
  func consumed(_ byteCount: Int) {
    lock.withLock {
      buffered -= byteCount
      taken += byteCount
    }
  }

  /// How many bytes the reader has taken so far.
  var takenBytes: Int { lock.withLock { taken } }

  /// Stops the request; the chunks end without an error.
  func cancel() {
    finish(throwing: nil)
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    if rearm() {
      continuation.yield(.response(response))
    }
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    let behind = lock.withLock {
      buffered += data.count
      return buffered > options.maxBufferedBytes
    }
    if behind {
      finish(throwing: .transport(message: "event stream consumer fell behind"))
    } else if rearm() {
      continuation.yield(.data(data))
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    // The redirect itself arrives as the response, and fails the stream as a non-2xx status.
    completionHandler(nil)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
  ) {
    finish(
      throwing: error.map {
        PlatformError.transport(
          message: "event stream failed: \(String(describing: $0).lowercased())")
      })
  }

  private func expire() {
    finish(throwing: .transport(message: "event stream idle for \(options.idleTimeoutDescription)"))
  }

  /// Restarts the idle timer, or returns `false` once the connection has ended.
  private func rearm() -> Bool {
    lock.withLock {
      guard !ended else { return false }
      timer?.schedule(deadline: .now() + options.idleTimeoutInterval)
      return true
    }
  }

  /// Ends the chunks once, with `error` or cleanly, and releases the session.
  private func finish(throwing error: PlatformError?) {
    let released: (URLSession?, (any DispatchSourceTimer)?)? = lock.withLock {
      guard !ended else { return nil }
      ended = true
      defer {
        self.session = nil
        self.timer = nil
      }
      return (self.session, self.timer)
    }
    guard let (session, timer) = released else { return }
    timer?.cancel()
    // Invalidating releases the session's hold on this delegate.
    session?.invalidateAndCancel()
    continuation.finish(throwing: error)
  }
}
