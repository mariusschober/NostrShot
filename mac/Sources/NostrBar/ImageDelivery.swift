import Foundation

extension AppServices {
    func configureBlossom(_ server: URL) {
        guard uploading.isEmpty, let valid = BlossomClient.serverURL(server.absoluteString) else { return }
        preferences.blossomServer = valid
        blossomServer = valid
    }

    private func stillAuthorized(_ post: ImagePost) -> Bool {
        !replacingKey && account.publicKey == post.author && blossomServer == post.server &&
        !post.destinations.isEmpty && Set(post.destinations).isSubset(of: Set(relays))
    }

    func startUpload(_ post: ImagePost, approval: Approval? = nil) {
        guard notes.state.uploads?.contains(post) == true, stillAuthorized(post),
              uploading.insert(post.id).inserted else { approval?.end(); return }
        imagePosts = notes.state.uploads ?? []
        uploadFailures[post.id] = nil
        let flight = Flight(relays: post.destinations, uploading: post.images.count)
        onFlight?(flight)
        onStatusChanged?()
        Task {
            defer {
                approval?.end()
                uploading.remove(post.id)
                imagePosts = notes.state.uploads ?? []
                onStatusChanged?()
            }
            do {
                guard networkMonitor.isSatisfied else { throw URLError(.notConnectedToInternet) }
                let uploads = try await uploadFiles(post, approval: approval)
                guard stillAuthorized(post) else { throw CancellationError() }
                let event = try await keyManager.signImageNote(content: post.caption.trimmingCharacters(in: .whitespacesAndNewlines),
                    images: post.images.map(\.image), uploads: uploads, author: post.author, approval: approval)
                guard stillAuthorized(post), event.pubkey == post.author else { throw CancellationError() }
                let signed = PendingNote(event: event, destinations: post.destinations)
                try notes.finish(post, signed: signed)
                deliver(signed, flight: flight)
            } catch {
                if error is CancellationError {
                    uploadFailures[post.id] = "Destinations changed"
                } else if error is URLError {
                    uploadFailures[post.id] = "Connection failed"
                } else {
                    uploadFailures[post.id] = (error as? LocalizedError)?.errorDescription ?? "Image post interrupted"
                    await refreshProtection()
                }
                flight.stage = .failed(uploadFailures[post.id] ?? "Image post interrupted")
                AppSound.play(.failure, enabled: preferences.playSound)
            }
        }
    }

    /// Keep a small number of active uploads and retain the user's chosen order.
    private func uploadFiles(_ post: ImagePost, approval: Approval?) async throws -> [UploadedImage] {
        let files = notes.files
        let uploader = self.uploader
        let keys = keyManager
        return try await withThrowingTaskGroup(of: (Int, UploadedImage).self) { group in
            var results = [Int: UploadedImage]()
            for (index, item) in post.images.enumerated() {
                if index >= 2, let (position, receipt) = try await group.next() { results[position] = receipt }
                guard stillAuthorized(post) else { throw CancellationError() }
                group.addTask {
                    try Task.checkCancellation()
                    return (index, try await uploader.upload(item.image, file: files.file(item),
                        server: post.server, author: post.author, keys: keys, approval: approval))
                }
            }
            for try await (index, receipt) in group { results[index] = receipt }
            guard results.count == post.images.count else { throw CancellationError() }
            return post.images.indices.compactMap { results[$0] }
        }
    }
}
