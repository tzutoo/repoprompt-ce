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
#endif
