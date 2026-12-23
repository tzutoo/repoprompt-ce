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
            // Windows corelibs JSONSerialization boxes every scalar as
            // NSNumber, and NSNumber casts to Bool by value (0 -> false),
            // so `value as? Bool` cannot disambiguate. Booleans carry the
            // C char objCType ("c"); JSON numbers are Int64/Double.
            guard let number = value as? NSNumber else {
                return value as? Bool
            }
            guard String(cString: number.objCType) == "c" else { return nil }
            return number.boolValue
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
