import Foundation

/// The service's door for a place given with the app closed, over HTTPS: no cookie, no cache, no redirect
/// followed; 8 s at most, and of the answer 64 KB. On the caller's thread, which waits for it.
final class PlaceDoor: NSObject, URLSessionTaskDelegate {
    static let shared = PlaceDoor()
    static let path = "/api/msg/v1/places"
    static let timeout: TimeInterval = 8
    static let mostAnswer = 64 * 1024

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func post(_ url: URL, _ body: Data, _ sig: String) -> PlaceAnswer {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(sig, forHTTPHeaderField: "x-place-sig")
        let done = DispatchSemaphore(value: 0)
        var answer = PlaceAnswer(status: 0, body: Data())
        session.dataTask(with: request) { data, response, _ in
            if let status = (response as? HTTPURLResponse)?.statusCode {
                let data = data ?? Data()
                answer = PlaceAnswer(status: status, body: data.count <= Self.mostAnswer ? data : Data())
            }
            done.signal()
        }.resume()
        done.wait()
        return answer
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
