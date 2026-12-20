#if !canImport(Combine)
    import Foundation

    /// Minimal cross-platform source-compatibility shims for non-UI targets that
    /// conform to `ObservableObject` / `@Published` on Apple platforms.
    public final class ObservableObjectPublisher: @unchecked Sendable {
        private let broadcaster = PlatformEventBroadcaster<Void>()

        public init() {}

        public func send() {
            broadcaster.send(())
        }

        public func stream() -> AsyncStream<Void> {
            broadcaster.stream()
        }
    }

    public protocol ObservableObject: AnyObject {
        var objectWillChange: ObservableObjectPublisher { get }
    }

    private let defaultObservableObjectPublishers = PlatformLockedState(initialState: [ObjectIdentifier: ObservableObjectPublisher]())

    public extension ObservableObject {
        var objectWillChange: ObservableObjectPublisher {
            let key = ObjectIdentifier(self)
            return defaultObservableObjectPublishers.withLock { map in
                if let existing = map[key] {
                    return existing
                }
                let created = ObservableObjectPublisher()
                map[key] = created
                return created
            }
        }
    }

    @propertyWrapper
    public struct Published<Value> {
        private final class Box: @unchecked Sendable {
            var value: Value
            let subject = PassthroughSubject<Value, Never>()

            init(_ value: Value) {
                self.value = value
            }
        }

        private let box: Box

        public init(wrappedValue: Value) {
            box = Box(wrappedValue)
        }

        public var wrappedValue: Value {
            get { box.value }
            set {
                box.value = newValue
                box.subject.send(newValue)
            }
        }

        /// Mirrors Combine: subscribing replays the current value, then
        /// forwards every subsequent assignment.
        public var projectedValue: AnyPublisher<Value, Never> {
            AnyPublisher { receiveValue in
                receiveValue(box.value)
                return box.subject.sink(receiveValue: receiveValue)
            }
        }
    }

    /// Minimal `AnyPublisher` stand-in: a subscription closure plus the
    /// operators headless call sites use (`sink`, `map`, `removeDuplicates`).
    public struct AnyPublisher<Output, Failure: Error>: @unchecked Sendable {
        private let subscribeBody: (@escaping (Output) -> Void) -> AnyCancellable

        public init(_ subscribeBody: @escaping (@escaping (Output) -> Void) -> AnyCancellable) {
            self.subscribeBody = subscribeBody
        }

        @discardableResult
        public func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
            subscribeBody(receiveValue)
        }

        public func eraseToAnyPublisher() -> AnyPublisher<Output, Failure> {
            self
        }

        public func map<T>(_ transform: @escaping (Output) -> T) -> AnyPublisher<T, Failure> {
            AnyPublisher<T, Failure> { receiveValue in
                sink { receiveValue(transform($0)) }
            }
        }
    }

    public extension AnyPublisher {
        func filter(_ isIncluded: @escaping (Output) -> Bool) -> AnyPublisher<Output, Failure> {
            AnyPublisher { receiveValue in
                self.sink { value in
                    if isIncluded(value) { receiveValue(value) }
                }
            }
        }
    }

    public extension AnyPublisher {
        func dropFirst(_ count: Int = 1) -> AnyPublisher<Output, Failure> {
            AnyPublisher { receiveValue in
                let lock = NSLock()
                var remaining = count
                return self.sink { value in
                    lock.lock()
                    if remaining > 0 {
                        remaining -= 1
                        lock.unlock()
                        return
                    }
                    lock.unlock()
                    receiveValue(value)
                }
            }
        }
    }

    public extension AnyPublisher {
        func prefix(_ count: Int) -> AnyPublisher<Output, Failure> {
            AnyPublisher { receiveValue in
                let lock = NSLock()
                var remaining = count
                var subscription: AnyCancellable?
                subscription = self.sink { value in
                    lock.lock()
                    if remaining > 0 {
                        remaining -= 1
                        let finished = remaining == 0
                        lock.unlock()
                        receiveValue(value)
                        if finished { subscription?.cancel() }
                    } else {
                        lock.unlock()
                    }
                }
                return subscription ?? AnyCancellable {}
            }
        }
    }

    /// Minimal `Publishers.MergeMany` stand-in: subscribes to every upstream
    /// and forwards all values; cancelling the result cancels all of them.
    public enum Publishers {
        public static func MergeMany<Output, Failure: Error>(
            _ upstreams: [AnyPublisher<Output, Failure>]
        ) -> AnyPublisher<Output, Failure> {
            AnyPublisher { receiveValue in
                var cancellables: [AnyCancellable] = []
                for upstream in upstreams {
                    cancellables.append(upstream.sink(receiveValue: receiveValue))
                }
                return AnyCancellable {
                    for cancellable in cancellables {
                        cancellable.cancel()
                    }
                }
            }
        }
    }

    public extension AnyPublisher where Output: Equatable {
        func removeDuplicates() -> AnyPublisher<Output, Failure> {
            AnyPublisher<Output, Failure> { receiveValue in
                let lock = NSLock()
                var last: Output?
                return self.sink { value in
                    lock.lock()
                    let isDuplicate = last == value
                    if !isDuplicate { last = value }
                    lock.unlock()
                    if !isDuplicate { receiveValue(value) }
                }
            }
        }
    }

    public final class AnyCancellable: Hashable, @unchecked Sendable {
        private let lock = NSLock()
        private var cancelHandler: (() -> Void)?

        public init(_ cancel: @escaping () -> Void) {
            cancelHandler = cancel
        }

        public func cancel() {
            lock.lock()
            let handler = cancelHandler
            cancelHandler = nil
            lock.unlock()
            handler?()
        }

        public func store(in set: inout Set<AnyCancellable>) {
            set.insert(self)
        }

        public static func == (lhs: AnyCancellable, rhs: AnyCancellable) -> Bool {
            ObjectIdentifier(lhs) == ObjectIdentifier(rhs)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(ObjectIdentifier(self))
        }

        deinit {
            cancel()
        }
    }

    public final class PassthroughSubject<Output, Failure: Error>: @unchecked Sendable {
        private let lock = NSLock()
        private var nextID: UInt64 = 0
        private var subscribers: [UInt64: (Output) -> Void] = [:]

        public init() {}

        public func send(_ input: Output) {
            lock.lock()
            let handlers = Array(subscribers.values)
            lock.unlock()
            for handler in handlers {
                handler(input)
            }
        }

        public func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable {
            lock.lock()
            nextID &+= 1
            let id = nextID
            subscribers[id] = receiveValue
            lock.unlock()
            return AnyCancellable { [weak self] in
                guard let self else { return }
                lock.lock()
                subscribers.removeValue(forKey: id)
                lock.unlock()
            }
        }

        public func filter(_ isIncluded: @escaping (Output) -> Bool) -> AnyPublisher<Output, Failure> {
            AnyPublisher { receiveValue in
                self.sink { value in
                    if isIncluded(value) { receiveValue(value) }
                }
            }
        }

        public func eraseToAnyPublisher() -> AnyPublisher<Output, Failure> {
            AnyPublisher { receiveValue in
                self.sink(receiveValue: receiveValue)
            }
        }
    }
#endif
