import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// The generated `URLSession` transport, refusing redirects so a call's `Authorization` header never
/// reaches another URL. Foundation on Linux copies every header onto the redirected request.
///
/// A refused redirect arrives as the response, and fails the call as a non-2xx status.
final class RedirectRefusingRequestBuilderFactory: RequestBuilderFactory, Sendable {
  func getNonDecodableBuilder<T>() -> RequestBuilder<T>.Type {
    Builder<T>.self
  }

  func getBuilder<T: Decodable>() -> RequestBuilder<T>.Type {
    DecodableBuilder<T>.self
  }

  final class Builder<T: Sendable>: URLSessionRequestBuilder<T>, @unchecked Sendable {
    override func createURLSession() -> any URLSessionProtocol {
      Session.shared.session
    }
  }

  final class DecodableBuilder<T: Decodable & Sendable>: URLSessionDecodableRequestBuilder<T>,
    @unchecked Sendable
  {
    override func createURLSession() -> any URLSessionProtocol {
      Session.shared.session
    }
  }

  /// The one session every call shares.
  // @unchecked Sendable: both properties are set once in `init` and never change.
  final class Session: @unchecked Sendable {
    static let shared = Session()
    let delegate = Delegate()
    let session: URLSession

    private init() {
      session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
    }
  }

  final class Delegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
}
