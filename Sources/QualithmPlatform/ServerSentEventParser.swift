/// Splits a Server-Sent Events body into frames as its bytes arrive, per the WHATWG parsing rules: a
/// leading BOM is dropped; lines end in CRLF, LF or CR; a blank line dispatches; `:` starts a
/// comment; one space after a field's colon is dropped; a frame with no `data:` line is dropped, as
/// is a frame the body ends before dispatching. A line, or a frame's data, longer than
/// `maxLineBytes` fails the stream.
struct ServerSentEventParser {
  /// The longest line, and the most data in one frame, a stream may send, in bytes.
  static let defaultMaxLineBytes = 1 << 20

  private static let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
  private static let cr = UInt8(ascii: "\r")
  private static let lf = UInt8(ascii: "\n")

  private let maxLineBytes: Int
  /// How many bytes of a leading BOM have matched, until the first other byte settles it.
  private var bomMatched = 0
  private var bomSettled = false
  /// Whether the last line ended in CR, so an LF that follows ends no second line.
  private var afterCR = false
  /// The current line's bytes so far; decoded only once the line is complete, so a character split
  /// across chunks decodes whole.
  private var line: [UInt8] = []
  private var name = ""
  private var data = ""
  private var hasData = false
  private var id: String?

  init(maxLineBytes: Int = defaultMaxLineBytes) {
    self.maxLineBytes = maxLineBytes
  }

  /// Reads one chunk of the body.
  ///
  /// - Parameter bytes: The chunk, as received.
  /// - Returns: The frames the chunk completes, in order.
  /// - Throws: ``PlatformError/transport(message:)`` when a line exceeds the limit.
  mutating func parse(_ bytes: some Sequence<UInt8>) throws(PlatformError) -> [ServerSentEvent] {
    var events: [ServerSentEvent] = []
    for byte in bytes {
      if !bomSettled {
        if byte == Self.bom[bomMatched] {
          bomMatched += 1
          if bomMatched == Self.bom.count {
            bomSettled = true
          }
          continue
        }
        // Not a BOM after all: the bytes matched so far are content.
        bomSettled = true
        for matched in Self.bom.prefix(bomMatched) {
          try consume(matched, into: &events)
        }
      }
      try consume(byte, into: &events)
    }
    return events
  }

  private mutating func consume(
    _ byte: UInt8, into events: inout [ServerSentEvent]
  )
    throws(PlatformError)
  {
    switch byte {
    case Self.cr:
      // A CR ends the line now; the next byte decides only whether it was a CRLF.
      afterCR = true
      try endLine(into: &events)
    case Self.lf:
      if afterCR {
        afterCR = false
      } else {
        try endLine(into: &events)
      }
    default:
      afterCR = false
      guard line.count < maxLineBytes else {
        throw .transport(message: "event stream line exceeds \(maxLineBytes) bytes")
      }
      line.append(byte)
    }
  }

  private mutating func endLine(into events: inout [ServerSentEvent]) throws(PlatformError) {
    let text = String(decoding: line, as: UTF8.self)
    line.removeAll(keepingCapacity: true)
    if text.isEmpty {
      if hasData {
        events.append(ServerSentEvent(name: name.isEmpty ? "message" : name, data: data, id: id))
      }
      name = ""
      data = ""
      hasData = false
      id = nil
      return
    }
    if text.hasPrefix(":") {
      return
    }
    let field: Substring
    var value: Substring
    if let colon = text.firstIndex(of: ":") {
      field = text[..<colon]
      value = text[text.index(after: colon)...]
      if value.hasPrefix(" ") {
        value = value.dropFirst()
      }
    } else {
      field = text[...]
      value = ""
    }
    switch field {
    case "event":
      name = String(value)
    case "data":
      guard data.utf8.count + value.utf8.count + (hasData ? 1 : 0) <= maxLineBytes else {
        throw .transport(message: "event stream frame exceeds \(maxLineBytes) bytes")
      }
      if hasData {
        data += "\n"
      }
      data += value
      hasData = true
    case "id":
      if !value.contains("\0") {
        id = String(value)
      }
    default:
      // `retry` and unknown fields are ignored.
      break
    }
  }
}
