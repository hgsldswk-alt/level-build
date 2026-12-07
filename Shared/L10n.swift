import Foundation

enum L {
    static func t(_ key: String) -> String { NSLocalizedString(key, comment: "") }
    static func f(_ key: String, _ args: CVarArg...) -> String { String(format: t(key), locale: Locale.current, arguments: args) }
    static func number(_ value: Double, decimals: Int = 1) -> String {
        guard value.isFinite else { return "—" }
        let scale = pow(10, Double(max(decimals, 0)))
        let shown = (value * scale).rounded() / scale
        return String(format: "%.*f", locale: Locale.current, decimals, shown == 0 ? 0 : value)
    }
}
