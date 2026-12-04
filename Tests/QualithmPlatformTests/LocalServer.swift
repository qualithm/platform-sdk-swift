import Dispatch
import Foundation

#if canImport(Glibc)
  import Glibc
#elseif canImport(Darwin)
  import Darwin
#endif

/// A plain HTTP server on a loopback port, so a stream reads from a real socket. Each connection's
/// request head is read, then `respond` writes the answer, on the connection's own thread.
// @unchecked Sendable: the mutable state is guarded by `lock`; the listener is set once in `init`.
final class LocalServer: @unchecked Sendable {
  /// One accepted connection, written to by `respond`.
  // @unchecked Sendable: `total`, `closed` and `requestHead` are guarded by `lock`; the socket is
  // set once.
  final class Connection: @unchecked Sendable {
    /// The request head, request line to blank line; empty until it has been read.
    var head: String { lock.withLock { requestHead } }
    private let socket: Int32
    private let lock = NSLock()
    private var total = 0
    private var requestHead = ""
    private var closed = false

    init(socket: Int32) {
      self.socket = socket
    }

    /// Reads the request head, up to its blank line.
    func readHead() {
      var head: [UInt8] = []
      var byte: UInt8 = 0
      while !head.suffix(4).elementsEqual(Array("\r\n\r\n".utf8)), recv(socket, &byte, 1, 0) == 1 {
        head.append(byte)
      }
      let text = String(decoding: head, as: UTF8.self)
      lock.withLock { requestHead = text }
    }

    /// The bytes written so far.
    var written: Int { lock.withLock { total } }

    /// Writes `data`, blocking while the peer isn't reading.
    ///
    /// - Returns: `false` once the peer has gone.
    @discardableResult func write(_ data: Data) -> Bool {
      var offset = 0
      while offset < data.count {
        let sent = data.withUnsafeBytes { buffer -> Int in
          guard let base = buffer.baseAddress else { return -1 }
          return send(socket, base + offset, data.count - offset, LocalServer.noSignal)
        }
        guard sent > 0 else { return false }
        offset += sent
        lock.withLock { total += sent }
      }
      return true
    }

    @discardableResult func write(_ text: String) -> Bool { write(Data(text.utf8)) }

    /// Closes the connection; closing it again does nothing.
    func close() {
      guard
        lock.withLock({ () -> Bool in
          defer { closed = true }
          return !closed
        })
      else { return }
      _ = shutdown(socket, Int32(SHUT_RDWR))
      #if canImport(Glibc)
        _ = Glibc.close(socket)
      #else
        _ = Darwin.close(socket)
      #endif
    }
  }

  #if canImport(Glibc)
    static let noSignal = Int32(MSG_NOSIGNAL)
  #else
    static let noSignal: Int32 = 0
  #endif

  let port: UInt16
  private let listener: Int32
  private let lock = NSLock()
  private var stopped = false
  private var accepted: [Connection] = []

  /// Starts listening.
  ///
  /// - Parameter respond: Writes the answer to one connection; it runs on its own thread.
  /// - Throws: `URLError` when the port can't be opened.
  init(respond: @escaping @Sendable (Connection) -> Void) throws {
    #if canImport(Glibc)
      let listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
    #else
      let listener = socket(AF_INET, SOCK_STREAM, 0)
    #endif
    self.listener = listener
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
        bind(listener, address, length) == 0 && listen(listener, 8) == 0
          && getsockname(listener, address, &length) == 0
      }
    }
    guard bound else { throw URLError(.cannotConnectToHost) }
    port = UInt16(bigEndian: address.sin_port)
    // The accept thread holds the server until `stop()`, then closes the listener itself.
    Thread.detachNewThread { [self] in
      defer {
        #if canImport(Glibc)
          _ = Glibc.close(listener)
        #else
          _ = Darwin.close(listener)
        #endif
      }
      while !isStopped {
        var poller = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        guard poll(&poller, 1, 50) > 0 else { continue }
        let socket = accept(listener, nil, nil)
        guard socket >= 0 else { continue }
        #if canImport(Darwin)
          var on: Int32 = 1
          setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        let connection = Connection(socket: socket)
        lock.withLock { accepted.append(connection) }
        Thread.detachNewThread {
          connection.readHead()
          respond(connection)
        }
      }
    }
  }

  var baseURL: String { "http://127.0.0.1:\(port)" }
  /// The connections accepted so far.
  var connections: [Connection] { lock.withLock { accepted } }
  private var isStopped: Bool { lock.withLock { stopped } }

  /// Stops listening and closes every connection.
  func stop() {
    let connections = lock.withLock {
      stopped = true
      return accepted
    }
    connections.forEach { $0.close() }
  }
}
