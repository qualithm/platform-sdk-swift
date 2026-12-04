import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// The Qualithm Platform API, authenticated with one API token.
///
/// Each generated `…API` type is one resource group from the spec. Run its calls through
/// ``call(_:)``, which hands them this client's configuration and turns every failure into a
/// ``PlatformError``:
///
/// ```swift
/// let platform = try PlatformClient()
/// let page = try await platform.call { try await DevicesAPI.listDevices(apiConfiguration: $0) }
/// ```
///
/// The event streams answer only Server-Sent Events, so read them with ``streamEvents(teamId:)``
/// and ``streamSharedDashboardEvents(shareToken:)`` rather than the generated
/// `EventsAPI.streamEvents` and `DashboardsAPI.streamSharedDashboardEvents`.
public struct PlatformClient: Sendable {
  /// The production API; `QUALITHM_API_URL` or `baseURL` points the client elsewhere.
  public static let defaultBaseURL = "https://api.qualithm.com"

  /// The generated client configuration every call uses.
  public let configuration: QualithmPlatformAPIConfiguration

  /// How the event streams connect.
  var streamOptions = EventStreamOptions()

  /// Creates a client.
  ///
  /// - Parameters:
  ///   - token: An API token (`qm_tok_…`). Defaults to `QUALITHM_API_TOKEN`.
  ///   - baseURL: The API's base URL. Defaults to `QUALITHM_API_URL`, else the production API.
  ///   - environment: Where the defaults are read from.
  ///   - requestBuilderFactory: The transport. Defaults to `URLSession`.
  /// - Throws: ``PlatformError/missingToken`` when no token is given or set.
  public init(
    token: String? = nil,
    baseURL: String? = nil,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    requestBuilderFactory: RequestBuilderFactory = URLSessionRequestBuilderFactory()
  ) throws(PlatformError) {
    let set = { (name: String) -> String? in environment[name].flatMap { $0.isEmpty ? nil : $0 } }
    guard let token = token ?? set("QUALITHM_API_TOKEN"), !token.isEmpty else {
      throw .missingToken
    }
    var base = baseURL ?? set("QUALITHM_API_URL") ?? Self.defaultBaseURL
    while base.hasSuffix("/") { base.removeLast() }
    configuration = QualithmPlatformAPIConfiguration(
      basePath: base,
      customHeaders: ["Authorization": "Bearer \(token)"],
      requestBuilderFactory: requestBuilderFactory,
      apiResponseQueue: DispatchQueue(label: "com.qualithm.platform.responses")
    )
  }

  /// Runs one generated call with this client's configuration.
  ///
  /// - Parameter operation: A generated call, given the configuration to pass as
  ///   `apiConfiguration`.
  /// - Returns: The call's decoded response.
  /// - Throws: ``PlatformError`` for every failure.
  public func call<T: Sendable>(
    _ operation: (QualithmPlatformAPIConfiguration) async throws -> T
  ) async throws(PlatformError) -> T {
    do {
      return try await operation(configuration)
    } catch let error as ErrorResponse {
      throw PlatformError.from(error)
    } catch let error as PlatformError {
      throw error
    } catch {
      throw .transport(message: "request failed: \(String(describing: error).lowercased())")
    }
  }

  /// Opens the team's live event stream: each `device.state` and `automation.run` as it happens,
  /// with the `sse:*` events that run the stream.
  ///
  /// - Parameter teamId: The team the token belongs to.
  /// - Returns: The stream; iterating it sends the request.
  public func streamEvents(teamId: String) -> EventStream<TeamEvent> {
    stream(
      path: "/v1/teams/\(Self.pathSegment(teamId))/events", headers: configuration.customHeaders
    ) {
      try TeamEvent.decode($0, with: $1)
    }
  }

  /// Opens a shared dashboard's live event stream, authenticated with its share link's token
  /// instead of this client's API token.
  ///
  /// - Parameter shareToken: The share link's token, sent as `Authorization: Share <token>` on
  ///   this stream's request only.
  /// - Returns: The stream; iterating it sends the request.
  public func streamSharedDashboardEvents(shareToken: String) -> EventStream<SharedDashboardEvent> {
    var headers = configuration.customHeaders
    for name in headers.keys where name.lowercased() == "authorization" {
      headers[name] = nil
    }
    headers["Authorization"] = "Share \(shareToken)"
    return stream(path: "/v1/shared/dashboard/events", headers: headers) {
      try SharedDashboardEvent.decode($0, with: $1)
    }
  }

  private func stream<Kind>(
    path: String, headers: [String: String],
    decode: @escaping @Sendable (ServerSentEvent, CodableHelper) throws -> Kind
  ) -> EventStream<Kind> {
    // A malformed base URL fails the first read, as a refused connection would.
    let request = URL(string: configuration.basePath + path).map { url in
      var request = URLRequest(url: url)
      for (name, value) in headers {
        request.setValue(value, forHTTPHeaderField: name)
      }
      request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
      request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
      return request
    }
    return EventStream(
      request: request, options: streamOptions, codableHelper: configuration.codableHelper,
      decode: decode)
  }

  /// One path segment, percent-encoded so it can't add segments of its own.
  private static func pathSegment(_ value: String) -> String {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "/")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
  }
}
