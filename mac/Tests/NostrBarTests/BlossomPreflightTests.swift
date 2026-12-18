import Foundation
import Testing
@testable import NostrBar

/// Explicitly opt in to a metadata-only BUD-06 check. No file or note is sent.
struct BlossomPreflightTests {
    private struct DisposableStore: IdentityStore {
        let data: Data
        func get(_ account: String) -> Data? { data }
        func set(_ data: Data, account: String) throws { throw CancellationError() }
        func remove(_ account: String) {}
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NOSTRBAR_PREFLIGHT"] == "1"))
    func publicServerPreflight() async throws {
        let identity = try Keys.generateIdentity()
        let manager = KeyManager(keychain: DisposableStore(data: identity.privateKey))
        let server = BlossomClient.defaultServerURL
        let hash = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() +
            UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var request = URLRequest(url: server.appending(path: "upload"))
        request.httpMethod = "HEAD"
        request.timeoutInterval = 10
        let auth = try await BlossomClient.uploadAuthorization(sha256: hash, server: server,
                                                               author: identity.publicKeyHex, keys: manager)
        request.setValue(auth, forHTTPHeaderField: "Authorization")
        request.setValue(hash, forHTTPHeaderField: "X-SHA-256")
        request.setValue("image/png", forHTTPHeaderField: "X-Content-Type")
        request.setValue("4096", forHTTPHeaderField: "X-Content-Length")
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (_, response) = try await session.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        print("BUD-06 HEAD status", http.statusCode)
        #expect(http.statusCode == 200)
    }
}
