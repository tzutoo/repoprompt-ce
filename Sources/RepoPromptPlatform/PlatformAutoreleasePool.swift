#if !canImport(Darwin)
    /// `autoreleasepool` is an Objective-C runtime facility and does not
    /// exist in Foundation on Linux/Windows, where reference counting is
    /// deterministic ARC without autorelease pools. The shim simply runs
    /// the body, preserving call-site shape.
    public func autoreleasepool<Result>(_ body: () throws -> Result) rethrows -> Result {
        try body()
    }
#endif
