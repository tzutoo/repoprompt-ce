#if canImport(CoreFoundation)
    import CoreFoundation
#endif
import Foundation

/// Cross-platform JSON scalar disambiguation replacing `CFGetTypeID` / `CFBooleanGetTypeID` checks.
public enum PlatformJSON {
    public static func isBoolean(_ value: Any) -> Bool {
        boolValue(value) != nil
    }

    public static func boolValue(_ value: Any) -> Bool? {
        #if canImport(CoreFoundation)
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                return nil
            }
            return number.boolValue
        #else
            return value as? Bool
        #endif
    }

    public static func integerValue(_ value: Any) -> Int64? {
        if boolValue(value) != nil {
            return nil
        }
        switch value {
        case let intValue as Int64:
            return intValue
        case let intValue as Int:
            return Int64(intValue)
        case let number as NSNumber:
            if let exact = Int64(number.stringValue) {
                return exact
            }
            let double = number.doubleValue
            guard double.isFinite else { return nil }
            return Int64(exactly: double)
        default:
            return nil
        }
    }

    public static func doubleValue(_ value: Any) -> Double? {
        if boolValue(value) != nil {
            return nil
        }
        switch value {
        case let doubleValue as Double:
            return doubleValue.isFinite ? doubleValue : nil
        case let floatValue as Float:
            let doubleValue = Double(floatValue)
            return doubleValue.isFinite ? doubleValue : nil
        case let intValue as Int64:
            return Double(intValue)
        case let intValue as Int:
            return Double(intValue)
        case let number as NSNumber:
            let doubleValue = number.doubleValue
            return doubleValue.isFinite ? doubleValue : nil
        default:
            return nil
        }
    }
}
