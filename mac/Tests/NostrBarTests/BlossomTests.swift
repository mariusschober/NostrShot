import CryptoKit
import Foundation
import Testing

@testable import NostrBar

struct BlossomTests {
    @Test func validatesAndNormalizesServerURLs() {
        #expect(BlossomClient.serverURL("HTTPS://Blobs.Example:443/")?.absoluteString == "https://blobs.example")
        #expect(BlossomClient.serverURL("https://blobs.example:8443/blossom/v1/")?.absoluteString == "https://blobs.example:8443/blossom/v1")
        for valid in ["https://localhost:7443", "https://blossom.local", "https://192.168.1.20", "https://[::1]:7443"] {
            #expect(BlossomClient.serverURL(valid)?.absoluteString == valid)
        }

        for invalid in [
            "http://blobs.example", "blobs.example", "https://me:password@blobs.example", "https://blobs.example?x=1",
            "https://blobs.example/#here", "https://blobs.example:65536", "https://blobs.example/a/../b",
            "https://blobs.example/./b", "https://blobs.example/a/%2e%2e/b", "https://blobs.example/a%2fb",
            "https://blobs.example/a//b", "https://blobs.example/a\\b", "https://blobs.example/a%0ab",
        ] {
            #expect(BlossomClient.serverURL(invalid) == nil, "Accepted \(invalid)")
        }
    }

    @Test func sendsSignedRawUploadAndAcceptsCDNDescriptor() async throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let expected = URL(string: "https://cdn.example/files/\(fixture.image.sha256).png")!

        let client = BlossomClient { request in
            #expect(request.url?.absoluteString == "https://blobs.example:8443/my/blossom/upload")
            #expect(request.httpMethod == "PUT")
            #expect(request.httpBody == fixture.body)
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/png")
            #expect(request.value(forHTTPHeaderField: "Content-Length") == String(fixture.body.count))
            #expect(request.value(forHTTPHeaderField: "X-SHA-256") == fixture.image.sha256)

            let auth = try #require(request.value(forHTTPHeaderField: "Authorization"))
            #expect(auth.hasPrefix("Nostr "))
            let token = auth.dropFirst("Nostr ".count)
            #expect(token.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil)
            let event = try Self.decodeAuthorization(auth)
            #expect(event.kind == 24_242)
            #expect(event.pubkey == fixture.author)
            #expect(!event.content.isEmpty)
            #expect(event.tags.contains(["t", "upload"]))
            #expect(event.tags.contains(["x", fixture.image.sha256]))
            #expect(event.tags.contains(["server", "blobs.example"]))
            let expirationTag = try #require(event.tags.first { $0.first == "expiration" })
            let expiry = try #require(expirationTag.last.flatMap(Int.init))
            let now = Int(Date().timeIntervalSince1970)
            #expect(event.createdAt < now)
            #expect(expiry > now && expiry - event.createdAt == 301)
            #expect(NostrEventFactory.internallyValid(event))

            return try fixture.response(to: request, url: expected.absoluteString, status: 201)
        }

        let uploaded = try await client.upload(fixture.image, file: fixture.file, server: fixture.server, author: fixture.author, keys: fixture.keys)
        #expect(uploaded == expected)
    }

    @Test func acceptsPreviouslyUploadedImageWithBareHashURL() async throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let url = "https://blobs.example/my/blossom/\(fixture.image.sha256)"
        let client = BlossomClient { request in try fixture.response(to: request, url: url, status: 200) }
        let uploaded = try await client.upload(fixture.image, file: fixture.file, server: fixture.server, author: fixture.author, keys: fixture.keys)
        #expect(uploaded.absoluteString == url)
    }

    @Test func authorizesExplicitIPServerWithHashScope() async throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let header = try await BlossomClient.uploadAuthorization(
            sha256: fixture.image.sha256, server: URL(string: "https://[::1]:7443/blossom")!,
            author: fixture.author, keys: fixture.keys
        )
        let event = try Self.decodeAuthorization(header)
        #expect(event.tags.contains(["x", fixture.image.sha256]))
        #expect(!event.tags.contains { $0.first == "server" })
        #expect(NostrEventFactory.internallyValid(event))
    }

    @Test func rejectsUnsafeURLsMismatchedDescriptorsAndRedirects() async throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let hash = fixture.image.sha256
        let url = "https://cdn.example/\(hash).png"
        for unsafe in [
            "http://cdn.example/\(hash).png", "https://me@cdn.example/\(hash).png",
            "https://cdn.example/\(hash).png\ninjected caption", "https://cdn.example/\(hash).png%0ainjected",
            "https://cdn.example/\(hash).png?size=small", "https://cdn.example/\(hash).png#fragment",
            "https://cdn.example/../\(hash).png", "https://cdn.example/\(String(repeating: "0", count: 64)).png",
        ] {
            let client = BlossomClient { request in try fixture.response(to: request, url: unsafe) }
            await #expect(throws: BlossomError.invalidResponse) {
                try await client.upload(fixture.image, file: fixture.file, server: fixture.server, author: fixture.author, keys: fixture.keys)
            }
        }

        let invalidDescriptors: [[String: any Sendable]] = [
            ["sha256": String(repeating: "0", count: 64)], ["size": 0], ["type": "text/html"], ["uploaded": 0],
        ]
        for overrides in invalidDescriptors {
            let client = BlossomClient { request in try fixture.response(to: request, url: url, overrides: overrides) }
            await #expect(throws: BlossomError.invalidResponse) {
                try await client.upload(fixture.image, file: fixture.file, server: fixture.server, author: fixture.author, keys: fixture.keys)
            }
        }

        let client = BlossomClient { request in try fixture.response(to: request, url: url, status: 307) }
        await #expect(throws: BlossomError.uploadRejected(307)) {
            try await client.upload(fixture.image, file: fixture.file, server: fixture.server, author: fixture.author, keys: fixture.keys)
        }
    }

    @Test func neverSendsIfAuthorOrFileChanged() async throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let client = BlossomClient { _ in
            Issue.record("Attempted network transport before verification")
            throw BlossomError.invalidResponse
        }

        await #expect(throws: EventError.authorChanged) {
            try await client.upload(fixture.image, file: fixture.file, server: fixture.server, author: "different author", keys: fixture.keys)
        }
        try Data(repeating: 0, count: fixture.body.count).write(to: fixture.file)
        await #expect(throws: BlossomError.imageChanged) {
            try await client.upload(fixture.image, file: fixture.file, server: fixture.server, author: fixture.author, keys: fixture.keys)
        }
    }

    @Test func signsKindOneWithMatchingIMetaAndSupportsImageOnly() async throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let image = fixture.image
        let url = URL(string: "https://cdn.example/\(image.sha256).png")!
        let tag = ["imeta", "url \(url.absoluteString)", "m image/png", "x \(image.sha256)", "dim 1x1", "size \(image.byteCount)"]

        for caption in ["", "Caption with \"quotes\" and a newline\nEnd."] {
            let event = try await fixture.keys.signImageNote(content: caption, images: [image], urls: [url], author: fixture.author)
            #expect(event.content == (caption.isEmpty ? url.absoluteString : "\(caption)\n\n\(url.absoluteString)"))
            #expect(event.tags == [tag])
            #expect(event.kind == 1)
            #expect(event.pubkey == fixture.author)
            #expect(NostrEventFactory.internallyValid(event))
        }

        await #expect(throws: EventError.authorChanged) {
            try await fixture.keys.signImageNote(content: "", images: [image], urls: [url], author: "different author")
        }
        await #expect(throws: EventError.invalidImageAttachment) {
            try await fixture.keys.signImageNote(content: "", images: [image], urls: [], author: fixture.author)
        }
    }

    private static func decodeAuthorization(_ header: String) throws -> NostrEvent {
        var base64 = header.dropFirst("Nostr ".count)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        let bytes = try #require(Data(base64Encoded: base64))
        let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        return NostrEvent(
            id: try #require(json["id"] as? String), pubkey: try #require(json["pubkey"] as? String),
            createdAt: try #require(json["created_at"] as? Int), kind: try #require(json["kind"] as? Int),
            tags: try #require(json["tags"] as? [[String]]), content: try #require(json["content"] as? String),
            signature: try #require(json["sig"] as? String)
        )
    }

    private struct Fixture: Sendable {
        let body: Data
        let image: ImageAttachment
        let file: URL
        let keys: KeyManager
        let author: String
        let server = URL(string: "https://blobs.example:8443/my/blossom")!

        init() throws {
            let identity = try Keys.generateIdentity()
            author = identity.publicKeyHex
            keys = KeyManager(keychain: FixtureIdentityStore(key: identity.privateKey))
            body = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a0BsAAAAASUVORK5CYII=")!
            image = ImageAttachment(
                sha256: hexEncode(SHA256.hash(data: body)), mimeType: "image/png", width: 1, height: 1, byteCount: body.count
            )
            file = FileManager.default.temporaryDirectory.appending(path: "blossom-test-\(UUID().uuidString).png")
            try body.write(to: file)
        }

        func removeFile() { try? FileManager.default.removeItem(at: file) }

        func response(
            to request: URLRequest, url: String, status: Int = 201, overrides: [String: any Sendable] = [:]
        ) throws -> (Data, HTTPURLResponse) {
            var descriptor: [String: Any] = [
                "url": url, "sha256": image.sha256, "size": image.byteCount, "type": image.mimeType, "uploaded": 1_767_225_600,
            ]
            for (field, value) in overrides { descriptor[field] = value }
            let requestURL = try #require(request.url)
            let response = try #require(HTTPURLResponse(
                url: requestURL, statusCode: status, httpVersion: nil, headerFields: nil
            ))
            return (try JSONSerialization.data(withJSONObject: descriptor), response)
        }
    }

    private struct FixtureIdentityStore: IdentityStore {
        let key: Data
        func get(_ account: String) throws -> Data? { key }
        func set(_ data: Data, account: String) throws {}
        func remove(_ account: String) {}
    }
}
