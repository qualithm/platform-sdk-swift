/// One Server-Sent Events frame, as sent.
struct ServerSentEvent: Sendable, Equatable {
  /// The `event:` field, or `message` when the frame has none.
  var name: String
  /// The `data:` lines, joined with `\n`.
  var data: String
  /// The frame's own `id:` field, if it has one.
  var id: String?
}
