import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

#if canImport(FoundationNetworking)
    package typealias HTTPBytes = AsyncThrowingStream<UInt8, Error>
#else
    package typealias HTTPBytes = URLSession.AsyncBytes
#endif

package struct HTTPResponse {
    package let data: Data
    package let http: HTTPURLResponse
}

package protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> HTTPResponse
    func bytes(for request: URLRequest) async throws -> (bytes: HTTPBytes, http: HTTPURLResponse)
}

package final class DefaultHTTPClient: HTTPClient, @unchecked Sendable {
    package static let uiCriticalClient = DefaultHTTPClient(configuration: DefaultHTTPClient.makeConfiguration(requestTimeout: 15, resourceTimeout: 30))
    package static let discoveryClient = DefaultHTTPClient(configuration: DefaultHTTPClient.makeConfiguration(requestTimeout: 15, resourceTimeout: 30))
    package static let aiClient = DefaultHTTPClient(configuration: DefaultHTTPClient.makeConfiguration(requestTimeout: 120, resourceTimeout: 120))
    package static let aiStreamingClient = DefaultHTTPClient(configuration: DefaultHTTPClient.makeConfiguration(requestTimeout: 120, resourceTimeout: 7200))

    private let session: URLSession
    private let configuration: URLSessionConfiguration

    package init(configuration: URLSessionConfiguration) {
        self.configuration = configuration
        session = URLSession(configuration: configuration)
    }

    package func data(for request: URLRequest) async throws -> HTTPResponse {
        #if canImport(FoundationNetworking)
            let box = URLSessionTaskCancellationBox()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let task = session.dataTask(with: request) { data, response, error in
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        guard let http = response as? HTTPURLResponse else {
                            continuation.resume(throwing: URLError(.badServerResponse))
                            return
                        }
                        continuation.resume(returning: HTTPResponse(data: data ?? Data(), http: http))
                    }
                    box.store(task)
                    task.resume()
                }
            } onCancel: {
                box.cancel()
            }
        #else
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return HTTPResponse(data: data, http: http)
        #endif
    }

    package func bytes(for request: URLRequest) async throws -> (bytes: HTTPBytes, http: HTTPURLResponse) {
        #if canImport(FoundationNetworking)
            return try await PlatformURLSessionByteStream.open(request: request, configuration: configuration)
        #else
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return (bytes: bytes, http: http)
        #endif
    }

    private static func makeConfiguration(requestTimeout: TimeInterval, resourceTimeout: TimeInterval) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        #if !canImport(FoundationNetworking)
            config.waitsForConnectivity = false
        #endif
        return config
    }
}

#if canImport(FoundationNetworking)
    private final class URLSessionTaskCancellationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionTask?
        private var cancelled = false

        func store(_ task: URLSessionTask) {
            lock.lock()
            let shouldCancel = cancelled
            self.task = task
            lock.unlock()
            if shouldCancel {
                task.cancel()
            }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let current = task
            lock.unlock()
            current?.cancel()
        }
    }

    /// Cross-platform `URLSessionDataDelegate` byte stream for Linux and Windows
    /// (`FoundationNetworking` does not implement `URLSession.AsyncBytes`).
    private final class PlatformURLSessionByteStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private static let maxBufferedBytes = 256 * 1024

        private let lock = NSLock()
        private var responseContinuation: CheckedContinuation<(bytes: HTTPBytes, http: HTTPURLResponse), Error>?
        private var byteContinuation: AsyncThrowingStream<UInt8, Error>.Continuation?
        private var stream: HTTPBytes?
        private var task: URLSessionDataTask?
        private var session: URLSession?
        private var finished = false

        static func open(
            request: URLRequest,
            configuration: URLSessionConfiguration
        ) async throws -> (bytes: HTTPBytes, http: HTTPURLResponse) {
            let bridge = PlatformURLSessionByteStream()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    bridge.start(request: request, configuration: configuration, continuation: continuation)
                }
            } onCancel: {
                bridge.cancel()
            }
        }

        private func start(
            request: URLRequest,
            configuration: URLSessionConfiguration,
            continuation: CheckedContinuation<(bytes: HTTPBytes, http: HTTPURLResponse), Error>
        ) {
            var capturedContinuation: AsyncThrowingStream<UInt8, Error>.Continuation?
            let byteStream = AsyncThrowingStream<UInt8, Error>(
                bufferingPolicy: .bufferingOldest(Self.maxBufferedBytes)
            ) { byteCont in
                capturedContinuation = byteCont
            }
            capturedContinuation?.onTermination = { [weak self] _ in
                self?.cancel()
            }

            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            let task = session.dataTask(with: request)

            lock.lock()
            if finished {
                lock.unlock()
                session.invalidateAndCancel()
                continuation.resume(throwing: CancellationError())
                return
            }
            responseContinuation = continuation
            byteContinuation = capturedContinuation
            stream = byteStream
            self.session = session
            self.task = task
            lock.unlock()

            task.resume()
        }

        private func cancel() {
            lock.lock()
            finished = true
            let respCont = responseContinuation
            responseContinuation = nil
            let byteCont = byteContinuation
            byteContinuation = nil
            stream = nil
            let currentTask = task
            task = nil
            let currentSession = session
            session = nil
            lock.unlock()

            currentTask?.cancel()
            currentSession?.invalidateAndCancel()
            respCont?.resume(throwing: CancellationError())
            byteCont?.finish(throwing: CancellationError())
        }

        func urlSession(
            _: URLSession,
            dataTask _: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard let http = response as? HTTPURLResponse else {
                completionHandler(.cancel)
                failAll(URLError(.badServerResponse))
                return
            }
            lock.lock()
            let respCont = responseContinuation
            responseContinuation = nil
            let readyStream = stream
            stream = nil
            lock.unlock()

            guard let respCont, let readyStream else {
                completionHandler(.cancel)
                return
            }
            respCont.resume(returning: (bytes: readyStream, http: http))
            completionHandler(.allow)
        }

        func urlSession(_: URLSession, dataTask _: URLSessionDataTask, didReceive data: Data) {
            lock.lock()
            let byteCont = byteContinuation
            lock.unlock()
            guard let byteCont else { return }
            for byte in data {
                if case .dropped = byteCont.yield(byte) {
                    failAll(URLError(.dataLengthExceedsMaximum))
                    return
                }
            }
        }

        func urlSession(_ session: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
            lock.lock()
            finished = true
            let respCont = responseContinuation
            responseContinuation = nil
            let byteCont = byteContinuation
            byteContinuation = nil
            stream = nil
            task = nil
            self.session = nil
            lock.unlock()

            if let error {
                respCont?.resume(throwing: error)
                byteCont?.finish(throwing: error)
            } else {
                respCont?.resume(throwing: URLError(.badServerResponse))
                byteCont?.finish()
            }
            session.finishTasksAndInvalidate()
        }

        private func failAll(_ error: Error) {
            lock.lock()
            finished = true
            let respCont = responseContinuation
            responseContinuation = nil
            let byteCont = byteContinuation
            byteContinuation = nil
            stream = nil
            let currentTask = task
            task = nil
            let currentSession = session
            session = nil
            lock.unlock()

            currentTask?.cancel()
            currentSession?.invalidateAndCancel()
            respCont?.resume(throwing: error)
            byteCont?.finish(throwing: error)
        }
    }
#endif
