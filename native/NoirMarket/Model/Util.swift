import Foundation

enum Money {
    static func gbp(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        let s = f.string(from: NSNumber(value: abs(value))) ?? "\(abs(value))"
        return (value < 0 ? "−£" : "£") + s
    }

    static func short(_ value: Int) -> String {
        let v = abs(value)
        let sign = value < 0 ? "−" : ""
        switch v {
        case 1_000_000...: return "\(sign)£\(String(format: v >= 10_000_000 ? "%.0f" : "%.1f", Double(v) / 1_000_000))M"
        case 100_000...: return "\(sign)£\(v / 1000)k"
        default: return sign + gbp(v)
        }
    }
}
