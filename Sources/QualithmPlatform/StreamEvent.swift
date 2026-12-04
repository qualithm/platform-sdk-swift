/// One event read from an ``EventStream``: what happened, and the frame's `id:` field.
public struct StreamEvent<Kind: Sendable>: Sendable {
  /// The frame's `id:` field, numbering this connection's events, or `nil` when it has none.
  public let id: String?
  /// The event, with its decoded payload.
  public let kind: Kind

  /// Creates an event.
  ///
  /// - Parameters:
  ///   - id: The frame's `id:` field.
  ///   - kind: The event.
  public init(id: String?, kind: Kind) {
    self.id = id
    self.kind = kind
  }
}

extension StreamEvent: Equatable where Kind: Equatable {}

extension StreamEvent: Hashable where Kind: Hashable {}
