import Foundation
import P256K

/// A signed Nostr event (NIP-01). All fields are lowercase-hex where applicable.
struct NostrEvent: Codable, Equatable, Sendable {
    var id: String
    var pubkey: String
    var createdAt: Int
    var kind: Int
    var tags: [[String]]
    var content: String
    var signature: String
}

enum EventError: LocalizedError, Equatable {
    case signingFailed
    case invalidKeyMaterial
    case authorChanged
    case invalidImageAttachment
    case invalidImageCaption
    case privateKeyInText

    var errorDescription: String? {
        switch self {
        case .signingFailed: "The Nostr event could not be signed."
        case .invalidKeyMaterial: "The private key could not be used."
        case .authorChanged: "The active account changed while publishing."
        case .invalidImageAttachment: "An attachment is missing valid image details."
        case .invalidImageCaption: "The caption contains an unsupported control character."
        case .privateKeyInText: "This text contains a private key. Nothing was sent."
        }
    }
}

enum NostrEventFactory {
    /// Builds and signs a plain text note (kind 1) from `content`.
    static func signedNote(content: String, identity: NostrIdentity, now: Date = Date()) throws -> NostrEvent {
        try signedEvent(kind: 1, content: content, tags: [], identity: identity, now: now)
    }

    static func validImageCaption(_ content: String) -> Bool {
        !content.unicodeScalars.contains { $0.value < 32 && !"\u{8}\t\n\u{c}\r".unicodeScalars.contains($0) }
    }

    static func signedImageNote(
        content: String, images: [ImageAttachment], uploads: [UploadedImage], identity: NostrIdentity, now: Date = Date()
    ) throws -> NostrEvent {
        guard !images.isEmpty, images.count == uploads.count else { throw EventError.invalidImageAttachment }
        guard validImageCaption(content) else {
            throw EventError.invalidImageCaption
        }

        var imageURLs: [String] = []
        var tags: [[String]] = []
        var seenURLs = Set<URL>()
        for (image, upload) in zip(images, uploads) {
            let url = upload.url
            guard BlossomClient.validImageMetadata(image), upload.sourceHash == image.sha256,
                  BlossomClient.blobURL(url.absoluteString, sha256: upload.sha256) != nil,
                  (1...ImagePreparation.maximumOutputBytes).contains(upload.byteCount),
                  upload.mimeType.wholeMatch(of: /image\/[a-z0-9][a-z0-9.+-]*/) != nil,
                  BlossomClient.validDimensions(upload.dimensions) else {
                throw EventError.invalidImageAttachment
            }
            guard seenURLs.insert(url).inserted else { continue }
            imageURLs.append(url.absoluteString)
            var tag = ["imeta", "url \(url.absoluteString)", "m \(upload.mimeType)", "x \(upload.sha256)"]
            if let dimensions = upload.dimensions { tag.append("dim \(dimensions)") }
            tag.append("size \(upload.byteCount)")
            tags.append(tag)
        }

        let links = imageURLs.joined(separator: "\n")
        let body = content.isEmpty ? links : content + "\n\n" + links
        return try signedEvent(kind: 1, content: body, tags: tags, identity: identity, now: now)
    }

    static func signedEvent(kind: Int, content: String, tags: [[String]], identity: NostrIdentity, now: Date) throws -> NostrEvent {
        let event = NostrEvent(
            id: "",
            pubkey: identity.publicKeyHex,
            createdAt: Int(now.timeIntervalSince1970),
            kind: kind,
            tags: tags,
            content: content,
            signature: ""
        )
        return try sign(event, privateKey: identity.privateKey)
    }

    /// Computes the canonical NIP-01 serialization of the pre-signature fields.
    static func serializedForID(_ event: NostrEvent) -> String {
        "[0,\"\(escape(event.pubkey))\",\(event.createdAt),\(event.kind),\(serializeTags(event.tags)),\"\(escape(event.content))\"]"
    }

    /// SHA-256 event id over the canonical serialization.
    static func computeID(_ event: NostrEvent) -> String {
        hexEncode(computeIDBytes(event))
    }

    /// Raw 32-byte id without hex encoding — used internally to avoid double
    /// hex encode/decode round-trip on signing (saves 2 allocations per publish).
    static func computeIDBytes(_ event: NostrEvent) -> [UInt8] {
        let digest = SHA256.hash(data: Data(serializedForID(event).utf8))
        return digest.withUnsafeBytes { Array($0) }
    }

    /// Signs an event, filling in `id` and `signature`.
    static func sign(_ event: NostrEvent, privateKey: Data) throws -> NostrEvent {
        guard privateKey.count == 32 else { throw EventError.invalidKeyMaterial }
        guard let key = try? P256K.Schnorr.PrivateKey(dataRepresentation: privateKey) else {
            throw EventError.invalidKeyMaterial
        }

        var signed = event
        let idBytes = computeIDBytes(signed)
        signed.id = hexEncode(idBytes)
        // BIP-340 signs the raw 32-byte event id; HashDigest wraps those exact bytes.
        let digest = SHA256Digest(idBytes)
        guard let signature = try? key.signature(for: digest) else { throw EventError.signingFailed }
        signed.signature = hexEncode(signature.dataRepresentation)
        return signed
    }

    /// Verifies that a signed event is internally consistent (id + Schnorr signature).
    /// Checked after every signature, before anything leaves this Mac.
    static func internallyValid(_ event: NostrEvent) -> Bool {
        guard event.id == computeID(withoutSignature: event) else { return false }
        guard let idBytes = Data(hexString: event.id), idBytes.count == 32,
              let sigBytes = Data(hexString: event.signature), sigBytes.count == 64,
              let pubBytes = Data(hexString: event.pubkey), pubBytes.count == 32
        else { return false }

        let xonly = P256K.Schnorr.XonlyKey(dataRepresentation: pubBytes)
        let digest = SHA256Digest(Array(idBytes))
        guard let signature = try? P256K.Schnorr.SchnorrSignature(dataRepresentation: sigBytes) else { return false }
        return xonly.isValidSignature(signature, for: digest)
    }

    static func computeID(withoutSignature event: NostrEvent) -> String {
        computeID(event)
    }

    /// The exact JSON array sent to relays: `["EVENT", {…}]`.
    static func relayMessage(_ event: NostrEvent) -> String {
        "[\"EVENT\",\(eventJSON(event))]"
    }

    /// Full event JSON on the wire. Field order follows NIP-01 examples.
    static func eventJSON(_ event: NostrEvent) -> String {
        """
        {"id":"\(event.id)","pubkey":"\(event.pubkey)","created_at":\(event.createdAt),"kind":\(event.kind),"tags":\(serializeTags(event.tags)),"content":"\(escape(event.content))","sig":"\(event.signature)"}
        """
    }

    // MARK: - Canonical serialization helpers

    /// Escapes exactly the characters NIP-01 requires; everything else passes through verbatim.
    static func escape(_ string: String) -> String {
        var out = String()
        out.reserveCapacity(string.count)
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\u{08}": out += "\\b"
            case "\u{09}": out += "\\t"
            case "\u{0A}": out += "\\n"
            case "\u{0C}": out += "\\f"
            case "\u{0D}": out += "\\r"
            case "\u{22}": out += "\\\""
            case "\u{5C}": out += "\\\\"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func serializeTags(_ tags: [[String]]) -> String {
        let encoded = tags.map { tag in
            "[" + tag.map { "\"\(escape($0))\"" }.joined(separator: ",") + "]"
        }
        return "[" + encoded.joined(separator: ",") + "]"
    }
}
