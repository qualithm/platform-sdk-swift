import Foundation

/// One event from a team's stream, read with ``PlatformClient/streamEvents(teamId:)``. Each case is
/// one SSE `event:` name and carries its `data:` as the generated model.
public enum TeamEvent: Sendable, Hashable {
  /// `sse:open`: the stream is open.
  case open(StreamOpen)
  /// `sse:gap`: events may have been missed; re-read the state you show. The server sends it only
  /// to a request carrying `Last-Event-ID`, which this reader never sends.
  case gap(StreamGap)
  /// `sse:heartbeat`: the stream is alive; ignore it.
  case heartbeat(StreamHeartbeat)
  /// `sse:keepalive`: keeps an idle connection open; ignore it.
  case keepalive(StreamKeepalive)
  /// `sse:rotate`: the server ends the stream after `closeInMs`; open a new one.
  case rotate(StreamRotate)
  /// `sse:error`: the stream's credential or access no longer holds; `sse:close` follows. Branch on
  /// its ``StreamError/errorCode``.
  case error(StreamError)
  /// `sse:close`: the stream's last event. Reconnect, unless an `sse:error` came first.
  case close(StreamClose)
  /// `device.state`: a device came online, reported, or went offline. Offline, it carries only
  /// `deviceId` and `online`.
  case deviceState(DeviceStateChange)
  /// `automation.run`: an automation run started or changed status.
  case automationRun(AutomationRun)
  /// An event this version doesn't know yet: its SSE `event:` name and raw `data:` field.
  case unknown(name: String, data: String)

  /// Decodes one frame's payload as the model its name names.
  static func decode(_ event: ServerSentEvent, with helper: CodableHelper) throws -> TeamEvent {
    let data = Data(event.data.utf8)
    switch event.name {
    case "sse:open": return .open(try helper.decode(StreamOpen.self, from: data).get())
    case "sse:gap": return .gap(try helper.decode(StreamGap.self, from: data).get())
    case "sse:heartbeat":
      return .heartbeat(try helper.decode(StreamHeartbeat.self, from: data).get())
    case "sse:keepalive":
      return .keepalive(try helper.decode(StreamKeepalive.self, from: data).get())
    case "sse:rotate": return .rotate(try helper.decode(StreamRotate.self, from: data).get())
    case "sse:error": return .error(try helper.decode(StreamError.self, from: data).get())
    case "sse:close": return .close(try helper.decode(StreamClose.self, from: data).get())
    case "device.state":
      return .deviceState(try helper.decode(DeviceStateChange.self, from: data).get())
    case "automation.run":
      return .automationRun(try helper.decode(AutomationRun.self, from: data).get())
    default: return .unknown(name: event.name, data: event.data)
    }
  }
}
