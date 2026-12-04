import Foundation
import Testing

@testable import QualithmPlatform

struct ServerSentEventParserTests {
  func parse(
    _ chunks: [String], maxLineBytes: Int = ServerSentEventParser.defaultMaxLineBytes
  )
    throws(PlatformError) -> [ServerSentEvent]
  {
    try parse(chunks.map { Array($0.utf8) }, maxLineBytes: maxLineBytes)
  }

  func parse(
    _ chunks: [[UInt8]], maxLineBytes: Int = ServerSentEventParser.defaultMaxLineBytes
  )
    throws(PlatformError) -> [ServerSentEvent]
  {
    var parser = ServerSentEventParser(maxLineBytes: maxLineBytes)
    var events: [ServerSentEvent] = []
    for chunk in chunks {
      events += try parser.parse(chunk)
    }
    return events
  }

  @Test func readsAFrame() throws {
    #expect(
      try parse(["id: 7\nevent: sse:open\ndata: {}\n\n"])
        == [ServerSentEvent(name: "sse:open", data: "{}", id: "7")])
  }

  @Test func skipsComments() throws {
    #expect(
      try parse([": ping\nevent: a\n:another\ndata: 1\n\n"])
        == [ServerSentEvent(name: "a", data: "1", id: nil)])
  }

  @Test func joinsDataLinesWithNewlines() throws {
    #expect(
      try parse(["data: one\ndata:two\ndata\ndata:  three\n\n"])
        == [ServerSentEvent(name: "message", data: "one\ntwo\n\n three", id: nil)])
  }

  @Test func readsEveryLineEnding() throws {
    let expected = [
      ServerSentEvent(name: "a", data: "1", id: nil),
      ServerSentEvent(name: "b", data: "2", id: nil),
      ServerSentEvent(name: "c", data: "3", id: nil),
    ]
    #expect(
      try parse(["event: a\r\ndata: 1\r\n\r\nevent: b\ndata: 2\n\nevent: c\rdata: 3\r\r"])
        == expected)
    // A CRLF split across chunks is one line ending, not two.
    #expect(
      try parse([
        "event: a\r", "\ndata: 1\r", "\n\r", "\nevent: b\ndata: 2\n\nevent: c\rdata: 3\r\r",
      ]) == expected)
  }

  @Test func dispatchesOnACarriageReturnWithoutWaiting() throws {
    var parser = ServerSentEventParser()
    #expect(
      try parser.parse(Array("data: 1\r\r".utf8)) == [
        ServerSentEvent(name: "message", data: "1", id: nil)
      ])
    #expect(
      try parser.parse(Array("\ndata: 2\n\n".utf8)) == [
        ServerSentEvent(name: "message", data: "2", id: nil)
      ])
  }

  @Test func dropsOneLeadingBOM() throws {
    let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
    #expect(
      try parse([bom + Array("data: 1\n\n".utf8)]) == [
        ServerSentEvent(name: "message", data: "1", id: nil)
      ])
    // Split across chunks.
    #expect(
      try parse([[0xEF], [0xBB], [0xBF] + Array("data: 1\n\n".utf8)]) == [
        ServerSentEvent(name: "message", data: "1", id: nil)
      ])
    // Only the first: a second BOM is part of the field name, so the line is ignored.
    #expect(
      try parse([bom + bom + Array("data: 1\n\ndata: 2\n\n".utf8)]) == [
        ServerSentEvent(name: "message", data: "2", id: nil)
      ])
    // A partial BOM is content.
    #expect(
      try parse([[0xEF] + Array("data: 1\n\ndata: 2\n\n".utf8)]) == [
        ServerSentEvent(name: "message", data: "2", id: nil)
      ])
  }

  @Test func dropsAFrameWithNoData() throws {
    #expect(
      try parse(["event: a\nid: 1\n\ndata: x\n\n"])
        == [ServerSentEvent(name: "message", data: "x", id: nil)])
  }

  @Test func dispatchesAnEmptyDataLine() throws {
    #expect(try parse(["data\n\n"]) == [ServerSentEvent(name: "message", data: "", id: nil)])
  }

  @Test func namesAFrameWithAnEmptyEventMessage() throws {
    #expect(
      try parse(["event:\ndata: x\n\n"]) == [ServerSentEvent(name: "message", data: "x", id: nil)])
  }

  @Test func ignoresAnIdContainingNull() throws {
    #expect(
      try parse(["id: 1\0\ndata: x\n\n"]) == [ServerSentEvent(name: "message", data: "x", id: nil)])
  }

  @Test func ignoresUnknownFields() throws {
    #expect(
      try parse(["retry: 10\nfoo: bar\ndata: x\n\n"]) == [
        ServerSentEvent(name: "message", data: "x", id: nil)
      ])
  }

  @Test func dropsAPartialFrame() throws {
    #expect(
      try parse(["data: 1\n\ndata: 2\n", "data: 3"]) == [
        ServerSentEvent(name: "message", data: "1", id: nil)
      ])
  }

  @Test func decodesACharacterSplitAcrossChunks() throws {
    let bytes = Array("data: é😀\n\n".utf8)
    let chunks = bytes.map { [$0] }
    #expect(try parse(chunks) == [ServerSentEvent(name: "message", data: "é😀", id: nil)])
  }

  @Test func capsALine() throws {
    #expect(
      try parse(["data: 12\n\n"], maxLineBytes: 8) == [
        ServerSentEvent(name: "message", data: "12", id: nil)
      ])
    #expect(throws: PlatformError.transport(message: "event stream line exceeds 8 bytes")) {
      try parse(["data: 1", "23\n\n"], maxLineBytes: 8)
    }
  }

  @Test func capsAFramesData() throws {
    #expect(
      try parse(["data: 1234\ndata: 5678\n\n"], maxLineBytes: 10)
        == [ServerSentEvent(name: "message", data: "1234\n5678", id: nil)])
    #expect(throws: PlatformError.transport(message: "event stream frame exceeds 10 bytes")) {
      try parse(["data: 1234\ndata: 5678\ndata: 9\n\n"], maxLineBytes: 10)
    }
  }
}
