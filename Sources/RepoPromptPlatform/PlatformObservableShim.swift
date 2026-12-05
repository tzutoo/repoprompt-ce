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
        public var wrappedValue: Value

        public init(wrappedValue: Value) {
            self.wrappedValue = wrappedValue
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
    }
#endif
