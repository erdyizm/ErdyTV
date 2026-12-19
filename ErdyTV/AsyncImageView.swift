import AppKit
import SwiftUI

nonisolated private final class ImageSessionDelegate: NSObject, URLSessionDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

actor ImageCache {
    static let shared = ImageCache()

    nonisolated(unsafe) private static let memoryCache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 500
        return cache
    }()

    private let session: URLSession
    private var inFlightTasks: [URL: Task<NSImage?, Never>] = [:]

    private init() {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 128 * 1024 * 1024
        )
        self.session = URLSession(
            configuration: configuration,
            delegate: ImageSessionDelegate(),
            delegateQueue: nil
        )
    }

    nonisolated func cachedImage(for url: URL) -> NSImage? {
        Self.memoryCache.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> NSImage? {
        if let cached = cachedImage(for: url) {
            return cached
        }

        if let existingTask = inFlightTasks[url] {
            return await existingTask.value
        }

        let task = Task<NSImage?, Never> { [session] in
            guard let (data, _) = try? await session.data(from: url),
                  let downloaded = NSImage(data: data) else {
                return nil
            }
            Self.memoryCache.setObject(downloaded, forKey: url as NSURL)
            return downloaded
        }

        inFlightTasks[url] = task
        let result = await task.value
        inFlightTasks[url] = nil
        return result
    }
}

struct AsyncImageView: View {
    let url: URL
    @State private var loadedImage: NSImage?

    var body: some View {
        Group {
            if let displayImage = loadedImage ?? ImageCache.shared.cachedImage(for: url) {
                Image(nsImage: displayImage)
                    .resizable()
            } else {
                Image(systemName: "tv")
                    .resizable()
                    .foregroundStyle(.gray)
            }
        }
        .task(id: url) {
            if let cached = ImageCache.shared.cachedImage(for: url) {
                loadedImage = cached
                return
            }
            loadedImage = nil
            loadedImage = await ImageCache.shared.image(for: url)
        }
    }
}
