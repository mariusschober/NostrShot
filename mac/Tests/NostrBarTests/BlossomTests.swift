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
        #expect(uploaded == UploadedImage(original: fixture.image, url: expected))
    }

    @Test func acceptsPreviouslyUploadedImageWithBareHashURL() async throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let url = "https://blobs.example/my/blossom/\(fixture.image.sha256)"
        let client = BlossomClient { request in
            try fixture.response(to: request, url: url, status: 200, overrides: ["nip94": ["optional": true]])
        }
        let uploaded = try await client.upload(fixture.image, file: fixture.file, server: fixture.server, author: fixture.author, keys: fixture.keys)
        #expect(uploaded.url.absoluteString == url)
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
            let event = try await fixture.keys.signImageNote(content: caption, images: [image], uploads: [UploadedImage(original: image, url: url)], author: fixture.author)
            #expect(event.content == (caption.isEmpty ? url.absoluteString : "\(caption)\n\n\(url.absoluteString)"))
            #expect(event.tags == [tag])
            #expect(event.kind == 1)
            #expect(event.pubkey == fixture.author)
            #expect(NostrEventFactory.internallyValid(event))
        }

        await #expect(throws: EventError.authorChanged) {
            try await fixture.keys.signImageNote(content: "", images: [image], uploads: [UploadedImage(original: image, url: url)], author: "different author")
        }
        await #expect(throws: EventError.invalidImageAttachment) {
            try await fixture.keys.signImageNote(content: "", images: [image], uploads: [], author: fixture.author)
        }
    }

    @Test func acceptsCapturedNostrBuildResponseOnlyForItsAuthor() throws {
        // Shared fixture from the real HTTP 201 response for a generated 96×96 JPEG.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "android/app/src/test/resources/nostr-build-optimized.json"))
        let image = ImageAttachment(
            sha256: "d5ac272fbb6ecb469a80c754192a40dd2aec2195551fb00ee1d29a1dd2058af2",
            mimeType: "image/jpeg", width: 96, height: 96, byteCount: 1232
        )
        let npub = "npub1yerrrcz2uvjsfzn09swfyxr3p03w38y60tkhcn9tlkj7g2c2xews3pag9w"
        let author = hexEncode(try Bech32.decode(npub).data)
        let origin = BlossomClient.defaultServerURL
        let result = try BlossomClient.receipt(data, image: image, origin: origin, author: author)
        #expect(result.sourceHash == image.sha256)
        #expect(result.sha256 == "66a3a038a40910d068910e660afb516fefb6f8271e0450f5faadd83961b70480")
        #expect(result.url.absoluteString == "https://\(npub).blossom.band/\(result.sha256).jpg")
        #expect(result.dimensions == "96x96")
        #expect(result.byteCount == 671)
        #expect(throws: BlossomError.invalidResponse) {
            try BlossomClient.receipt(data, image: image, origin: origin, author: String(repeating: "0", count: 64))
        }
        #expect(throws: BlossomError.invalidResponse) {
            try BlossomClient.receipt(data, image: image, origin: URL(string: "https://other.example")!, author: author)
        }
    }

    @Test func signsPublicMetadataAfterOptimization() async throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let hash = String(repeating: "ab", count: 32)
        let url = "https://image.nostr.build/\(hash).jpg"
        let tags = [["ox", fixture.image.sha256], ["x", hash], ["m", "image/jpeg"], ["size", "512"], ["url", url]]
        for withDimensions in [false, true] {
            let client = BlossomClient { request in
                #expect(request.value(forHTTPHeaderField: "X-SHA-256") == fixture.image.sha256)
                #expect(request.httpBody == fixture.body)
                return try fixture.response(to: request, url: url, status: withDimensions ? 201 : 200, overrides: [
                    "sha256": hash, "size": 512, "type": "image/jpeg",
                    "nip94": withDimensions ? tags + [["dim", "48x32"]] : tags
                ])
            }
            let upload = try await client.upload(fixture.image, file: fixture.file, server: BlossomClient.defaultServerURL,
                                                 author: fixture.author, keys: fixture.keys)
            let event = try await fixture.keys.signImageNote(content: "Caption", images: [fixture.image],
                                                             uploads: [upload], author: fixture.author)
            var tag = ["imeta", "url \(url)", "m image/jpeg", "x \(hash)"]
            if withDimensions { tag.append("dim 48x32") }
            tag.append("size 512")
            #expect(event.tags == [tag])
            #expect(event.content == "Caption\n\n\(url)")
            #expect(NostrEventFactory.internallyValid(event))
        }
    }

    @Test func rejectsUnlinkedOptimizationsAndUntrustedHosts() throws {
        let fixture = try Fixture()
        defer { fixture.removeFile() }
        let hash = String(repeating: "cd", count: 32)
        let url = "https://image.nostr.build/\(hash).png"
        let tags = [["ox", fixture.image.sha256], ["x", hash], ["m", "image/png"], ["size", "51"], ["url", url]]
        func reject(_ fields: [[String]], link: String) throws {
            let data = try JSONSerialization.data(withJSONObject: [
                "uploaded": 1, "url": link, "sha256": hash, "size": 51, "type": "image/png", "nip94": fields
            ] as [String: Any])
            #expect(throws: BlossomError.invalidResponse) {
                try BlossomClient.receipt(data, image: fixture.image, origin: BlossomClient.defaultServerURL,
                                          author: fixture.author)
            }
        }
        for i in tags.indices {
            var changed = tags
            changed[i][1] = "wrong"
            try reject(changed, link: url)
        }
        try reject([], link: url)
        try reject(tags + [tags[0]], link: url)
        try reject(tags + [["dim", "10x20\ninjected"]], link: url)
        for host in ["nostr.build.example", "other.blossom.band", "image.nostr.build:8443"] {
            let link = "https://\(host)/\(hash).png"
            try reject(Array(tags.dropLast()) + [["url", link]], link: link)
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
