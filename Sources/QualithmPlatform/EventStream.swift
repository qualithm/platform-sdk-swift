import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// A live event stream from the API, read one event at a time.
///
/// Iterating sends the request, and each iteration opens its own connection:
///
/// ```swift
/// for try await event in platform.streamEvents(teamId: teamId) {
///   print(event.kind)
/// }
/// ```
///
/// The stream doesn't reconnect. It ends after yielding `sse:close`: open a new one, unless an
/// `sse:error` came first. It never sends `Last-Event-ID`, so a new stream starts fresh rather
/// than resuming, and missed events aren't replayed: re-read the state you show.
///
/// Cancelling the reading task, or leaving the loop, stops the request and ends the stream
/// quietly, without an error. Every other failure throws a ``PlatformError``: the API's error
/// response, a stream that drops before `sse:close`, or one that sends nothing for 45 seconds,
/// which is a cue to reconnect.
///
/// Events wait for you while you handle one, up to 4 MiB of them. A reader further behind
/// fails with ``PlatformError/transport(message:)`` rather than buffer without limit: reconnect,
/// and handle slow work off the reading loop.
public struct EventStream<Kind: Sendable>: AsyncSequence, Sendable {
  /// One event and its frame's `id:`.
  public typealias Element = StreamEvent<Kind>
  /// Every failure is a ``PlatformError``.
  public typealias Failure = PlatformError

  /// The request, or why it can't be sent.
  let request: Result<URLRequest, PlatformError>
  let options: EventStreamOptions
  let codableHelper: CodableHelper
  let decode: @Sendable (ServerSentEvent, CodableHelper) throws -> Kind

  /// Starts reading the stream.
  ///
  /// - Returns: An iterator that sends the request on its first ``Iterator/next()``.
  public func makeAsyncIterator() -> Iterator {
    Iterator(
      reader: Reader(
        request: request.map { EventStreamConnection(request: $0, options: options) },
        codableHelper: codableHelper, decode: decode))
  }

  /// Reads one connection's events; dropping it stops the request.
  public struct Iterator: AsyncIteratorProtocol {
    let reader: Reader

    /// Waits for the next event.
    ///
    /// - Returns: The event, or `nil` once the stream has yielded `sse:close` or the reading task
    ///   was cancelled.
    /// - Throws: ``PlatformError`` when the stream fails or an event doesn't decode.
    public mutating func next() async throws(PlatformError) -> StreamEvent<Kind>? {
      try await reader.next(isolation: nil)
    }

    /// Waits for the next event, on the caller's actor.
    ///
    /// - Parameter actor: The caller's actor.
    /// - Returns: The event, or `nil` once the stream has yielded `sse:close` or the reading task
    ///   was cancelled.
    /// - Throws: ``PlatformError`` when the stream fails or an event doesn't decode.
    public mutating func next(
      isolation actor: isolated (any Actor)?
    ) async throws(PlatformError)
      -> StreamEvent<Kind>?
    {
      try await reader.next(isolation: actor)
    }
  }

  /// One connection's read state. A class so that releasing the iterator stops the request.
  final class Reader {
    let request: Result<EventStreamConnection, PlatformError>
    var connection: EventStreamConnection? { try? request.get() }
    private let codableHelper: CodableHelper
    private let decode: @Sendable (ServerSentEvent, CodableHelper) throws -> Kind
    private var chunks: AsyncThrowingStream<EventStreamConnection.Chunk, any Error>.Iterator
    private var parser = ServerSentEventParser()
    private var pending: [ServerSentEvent] = []
    private var started = false
    private var streaming = false
    private var ended = false

    init(
      request: Result<EventStreamConnection, PlatformError>, codableHelper: CodableHelper,
      decode: @escaping @Sendable (ServerSentEvent, CodableHelper) throws -> Kind
    ) {
      self.request = request
      let connection = try? request.get()
      self.codableHelper = codableHelper
      self.decode = decode
      chunks = (connection?.chunks ?? AsyncThrowingStream { $0.finish() }).makeAsyncIterator()
    }

    deinit {
      connection?.cancel()
    }

    func next(
      isolation actor: isolated (any Actor)?
    ) async throws(PlatformError)
      -> StreamEvent<Kind>?
    {
      guard !ended else { return nil }
      if !started {
        started = true
        guard !Task.isCancelled else {
          end()
          return nil
        }
        do {
          try request.get().start()
        } catch {
          end()
          throw error
        }
      }
      do {
        while pending.isEmpty {
          guard let chunk = try await chunks.next(isolation: actor) else {
            end()
            if Task.isCancelled {
              return nil
            }
            // Only sse:close ends a stream; a body that just stops is a dropped connection.
            throw PlatformError.transport(message: "event stream ended before sse:close")
          }
          switch chunk {
          case .response(let response):
            guard try await accept(response, isolation: actor) else {
              end()
              return nil
            }
          case .data(let data):
            connection?.consumed(data.count)
            pending += try parser.parse(data)
          }
        }
        return try decodeNext()
      } catch let error as PlatformError {
        end()
        throw error
      } catch {
        // The connection throws only PlatformError; anything else is the stream's own failure.
        end()
        throw .transport(message: "event stream failed: \(String(describing: error).lowercased())")
      }
    }

    private func decodeNext() throws(PlatformError) -> StreamEvent<Kind> {
      let event = pending.removeFirst()
      let kind: Kind
      do {
        kind = try decode(event, codableHelper)
      } catch {
        // The decoder's message can quote the payload, so it stays out of the error.
        end()
        throw .transport(message: "event \(event.name) doesn't decode")
      }
      if event.name == "sse:close" {
        end()
      }
      return StreamEvent(id: event.id, kind: kind)
    }

    /// Throws the error a response carries, or a content type that isn't an event stream.
    ///
    /// - Returns: `false` when the reading task was cancelled while an error response was read.
    private func accept(
      _ response: URLResponse, isolation actor: isolated (any Actor)?
    )
      async throws -> Bool
    {
      guard !streaming else { return true }
      guard let http = response as? HTTPURLResponse else {
        throw PlatformError.transport(message: "event stream got no http response")
      }
      guard (200..<300).contains(http.statusCode) else {
        var body = Data()
        while body.count < Self.maxErrorBodyBytes,
          case .data(let data)? = try? await chunks.next(isolation: actor)
        {
          connection?.consumed(data.count)
          body += data
        }
        if Task.isCancelled {
          return false
        }
        throw PlatformError.from(status: http.statusCode, body: body.prefix(Self.maxErrorBodyBytes))
      }
      let type = http.value(forHTTPHeaderField: "Content-Type")?
        .split(separator: ";", maxSplits: 1).first?
        .trimmingCharacters(in: .whitespaces).lowercased()
      guard type == "text/event-stream" else {
        throw PlatformError.transport(
          message: "event stream answered with \(type ?? "no content type")")
      }
      streaming = true
      return true
    }

    /// The most of an error response read for its envelope.
    private static var maxErrorBodyBytes: Int { 64 << 10 }

    private func end() {
      ended = true
      pending.removeAll()
      connection?.cancel()
    }
  }
}
