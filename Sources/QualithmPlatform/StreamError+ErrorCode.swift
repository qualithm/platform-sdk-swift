extension StreamError {
  /// The payload's stable code. Branch on it, never on `message`; a code this version doesn't know
  /// yet reads as ``PlatformErrorCode/unknown``.
  public var errorCode: PlatformErrorCode { PlatformErrorCode(code: code) }
}
