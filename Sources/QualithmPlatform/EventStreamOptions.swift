import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// How a ``PlatformClient`` connects its event streams. Internal, so tests can shorten the timeout
/// and answer the request themselves.
struct EventStreamOptions: Sendable {
  /// Heartbeats arrive about every 10 seconds, so this much silence means a dead stream.
  static let defaultIdleTimeout = Duration.seconds(45)

  /// How long a stream may wait for its response, or for its next bytes, before it fails.
  var idleTimeout = defaultIdleTimeout
  /// The session configuration each stream connects with.
  var makeSessionConfiguration: @Sendable () -> URLSessionConfiguration = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    return configuration
  }

  var idleTimeoutSeconds: TimeInterval {
    let (seconds, attoseconds) = idleTimeout.components
    return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
  }

  var idleTimeoutInterval: DispatchTimeInterval {
    .nanoseconds(Int(idleTimeoutSeconds * 1e9))
  }

  /// The timeout as an error message names it: `45s`, `0.2s`.
  var idleTimeoutDescription: String {
    let seconds = idleTimeoutSeconds
    return seconds == seconds.rounded() ? "\(Int(seconds))s" : "\(seconds)s"
  }
}
