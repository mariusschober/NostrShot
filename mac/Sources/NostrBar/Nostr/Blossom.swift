import CryptoKit
import Darwin
import Foundation

/// Metadata of the publicly served bytes. Local attachments stay unchanged for recovery.
struct UploadedImage: Sendable, Equatable {
    let sourceHash: String
    let url: URL
    let sha256: String
    let mimeType: String
    let byteCount: Int
    let dimensions: String?
}

extension UploadedImage {
    init(original: ImageAttachment, url: URL) {
        self.init(sourceHash: original.sha256, url: url, sha256: original.sha256,
                  mimeType: original.mimeType, byteCount: original.byteCount,
                  dimensions: "\(original.width)x\(original.height)")
    }
}

protocol ImageUploading: Sendable {
    func upload(_ image: ImageAttachment, file: URL, server: URL, author: String, keys: KeyManager,
                approval: Approval?) async throws -> UploadedImage
}

extension ImageUploading {
    func upload(_ image: ImageAttachment, file: URL, server: URL, author: String,
                keys: KeyManager) async throws -> UploadedImage {
        try await upload(image, file: file, server: server, author: author, keys: keys, approval: nil)
    }
}

enum BlossomError: LocalizedError, Equatable {
    case invalidServer
    case invalidImage
    case imageChanged
    case invalidResponse
    case uploadRejected(Int)

    var errorDescription: String? {
        switch self {
        case .invalidServer: "Enter a valid HTTPS Blossom server URL."
        case .invalidImage: "This image has invalid attachment metadata."
        case .imageChanged: "The attachment file changed after it was added."
        case .invalidResponse: "Could not verify the uploaded image. The file may already be public."
        case .uploadRejected(let status): "The Blossom server rejected the upload (HTTP \(status))."
        }
    }
}

struct BlossomClient: ImageUploading {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let defaultServerURL = URL(string: "https://blossom.nostr.build")!
    private static let maximumDescriptorBytes = 32 * 1024
    private let send: Transport

    init() {
        self.init(send: Self.sendUpload)
    }

    init(send: @escaping Transport) {
        self.send = send
    }

    static func serverURL(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = httpsComponents(trimmed),
              let segments = pathSegments(components.percentEncodedPath, allowingTrailingSlash: true) else { return nil }
        components.scheme = "https"
        components.host = components.host?.lowercased()
        components.path = segments.isEmpty ? "" : "/" + segments.joined(separator: "/")
        if components.port == 443 { components.port = nil }
        return components.url
    }

    static func uploadAuthorization(sha256: String, server: URL, author: String, keys: KeyManager,
                                    approval: Approval? = nil) async throws -> String {
        // URL.host() removes the brackets around IPv6. Use the same host
        // representation as serverURL so an IPv6 literal is never a domain tag.
        guard let origin = serverURL(server.absoluteString),
              let host = URLComponents(url: origin, resolvingAgainstBaseURL: false)?.host else {
            throw BlossomError.invalidServer
        }
        guard validSHA256(sha256) else { throw BlossomError.invalidImage }
        // BUD-11 server scopes are domain names. IP literals still use short-lived, hash-scoped tokens.
        let event = try await keys.signBlossomUpload(sha256: sha256, host: isIPAddress(host) ? nil : host,
                                                    author: author, approval: approval)
        let token = Data(NostrEventFactory.eventJSON(event).utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "Nostr \(token)"
    }

    func upload(_ image: ImageAttachment, file: URL, server: URL, author: String, keys: KeyManager,
                approval: Approval?) async throws -> UploadedImage {
        guard let origin = Self.serverURL(server.absoluteString) else { throw BlossomError.invalidServer }
        guard Self.validImageMetadata(image), file.isFileURL else { throw BlossomError.invalidImage }
        try Task.checkCancellation()

        let body: Data
        do {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw BlossomError.invalidImage
            }
            let attachment = try FileHandle(forReadingFrom: file)
            defer { try? attachment.close() }
            guard let data = try attachment.read(upToCount: image.byteCount + 1), data.count == image.byteCount,
                  hexEncode(SHA256.hash(data: data)) == image.sha256 else { throw BlossomError.imageChanged }
            body = data
        }

        let endpoint = origin.appending(path: "upload", directoryHint: .notDirectory)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "PUT"
        request.httpBody = body
        request.setValue(image.mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
        request.setValue(image.sha256, forHTTPHeaderField: "X-SHA-256")
        request.setValue(
            try await Self.uploadAuthorization(sha256: image.sha256, server: origin, author: author, keys: keys,
                                               approval: approval),
            forHTTPHeaderField: "Authorization"
        )

        try Task.checkCancellation()
        let (data, response) = try await send(request)
        try Task.checkCancellation()
        guard response.url == endpoint else { throw BlossomError.invalidResponse }
        guard response.statusCode == 200 || response.statusCode == 201 else {
            throw BlossomError.uploadRejected(response.statusCode)
        }
        return try Self.receipt(data, image: image, origin: origin, author: author)
    }

    static func receipt(_ data: Data, image: ImageAttachment, origin: URL, author: String) throws -> UploadedImage {
        guard data.count <= maximumDescriptorBytes,
              let blob = try? JSONDecoder().decode(BlobDescriptor.self, from: data),
              blob.uploaded > 0, (1...ImagePreparation.maximumOutputBytes).contains(blob.size),
              let url = blobURL(blob.url, sha256: blob.sha256) else { throw BlossomError.invalidResponse }

        if origin == defaultServerURL {
            guard let host = url.host()?.lowercased(), (url.port ?? 443) == 443,
                  let key = Data(hexString: author), key.count == 32,
                  let npub = try? Bech32.encode(hrp: "npub", data: Array(key)),
                  host == "nostr.build" || host.hasSuffix(".nostr.build") || host == "\(npub).blossom.band"
            else { throw BlossomError.invalidResponse }
        }
        if blob.sha256 == image.sha256 {
            guard blob.size == image.byteCount,
                  blob.type == image.mimeType || blob.type == "application/octet-stream"
            else { throw BlossomError.invalidResponse }
            return UploadedImage(original: image, url: url)
        }

        // The default service can optimize even a raw PUT. Require an unambiguous
        // NIP-94 link from the authorized original (ox) to the served file (x).
        guard origin == defaultServerURL,
              ["image/jpeg", "image/png", "image/webp", "image/avif"].contains(blob.type),
              let tags = try? JSONDecoder().decode(Optimization.self, from: data).nip94 else {
            throw BlossomError.invalidResponse
        }
        var values: [String: String] = [:]
        for tag in tags {
            guard let field = tag.first, ["ox", "x", "m", "url", "size", "dim"].contains(field) else { continue }
            guard tag.count == 2, values[field] == nil else { throw BlossomError.invalidResponse }
            values[field] = tag[1]
        }
        guard values["ox"] == image.sha256, values["x"] == blob.sha256, values["url"] == blob.url,
              values["size"] == String(blob.size), values["m"] == blob.type,
              validDimensions(values["dim"]) else { throw BlossomError.invalidResponse }
        return UploadedImage(sourceHash: image.sha256, url: url, sha256: blob.sha256,
                             mimeType: blob.type, byteCount: blob.size, dimensions: values["dim"])
    }

    static func validDimensions(_ dimensions: String?) -> Bool {
        guard let dimensions else { return true }
        return dimensions.wholeMatch(of: /[1-9][0-9]{0,5}x[1-9][0-9]{0,5}/) != nil
    }

    static func validImageMetadata(_ image: ImageAttachment) -> Bool {
        validSHA256(image.sha256) && (1...ImagePreparation.maximumOutputBytes).contains(image.byteCount) &&
            image.width > 0 && image.height > 0 &&
            image.mimeType.wholeMatch(of: /image\/[a-z0-9][a-z0-9.+-]*/) != nil
    }

    static func blobURL(_ input: String, sha256: String) -> URL? {
        guard validSHA256(sha256), let components = httpsComponents(input),
              let name = pathSegments(components.percentEncodedPath, allowingTrailingSlash: false)?.last else { return nil }
        if name == sha256 { return components.url }
        guard name.hasPrefix("\(sha256).") else { return nil }
        let fileExtension = name.dropFirst(sha256.count + 1)
        guard fileExtension.wholeMatch(of: /[A-Za-z0-9]{1,12}/) != nil else { return nil }
        return components.url
    }

    private static func pathSegments(_ path: String, allowingTrailingSlash: Bool) -> [Substring]? {
        if path.isEmpty { return [] }
        guard path.hasPrefix("/") else { return nil }
        var remainder = path.dropFirst()
        if allowingTrailingSlash, remainder.hasSuffix("/") { remainder = remainder.dropLast() }
        if remainder.isEmpty { return path == "/" && allowingTrailingSlash ? [] : nil }

        let segments = remainder.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.allSatisfy({ $0 != "." && $0 != ".." && $0.wholeMatch(of: /[A-Za-z0-9._~-]+/) != nil }) else {
            return nil
        }
        return segments
    }

    private static func validSHA256(_ value: String) -> Bool {
        value.wholeMatch(of: /[a-f0-9]{64}/) != nil
    }

    private static func isIPAddress(_ host: String) -> Bool {
        if host.hasPrefix("["), host.hasSuffix("]") {
            var address = in6_addr()
            return inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &address) == 1
        }
        var address = in_addr()
        return inet_pton(AF_INET, host, &address) == 1
    }

    private static func httpsComponents(_ input: String) -> URLComponents? {
        guard let url = URL(string: input, encodingInvalidCharacters: false),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              let host = components.host?.lowercased(), host.utf8.count <= 253,
              components.encodedHost?.lowercased() == host,
              isIPAddress(host) || host.wholeMatch(of: /(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)*[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?/) != nil,
              components.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return components
    }

    private static func sendUpload(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw BlossomError.invalidResponse }
        guard http.statusCode == 200 || http.statusCode == 201 else { return (Data(), http) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximumDescriptorBytes else { throw BlossomError.invalidResponse }
            data.append(byte)
        }
        return (data, http)
    }
}

private struct BlobDescriptor: Decodable {
    let url: String
    let sha256: String
    let size: Int
    let type: String
    let uploaded: Int
}

// Decode this extension only for optimized uploads. Exact copies need no NIP-94 fields.
private struct Optimization: Decodable {
    let nip94: [[String]]
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
