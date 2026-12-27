import Foundation

/// Cadence exacte : 23,976 vaut 24000/1001.
public struct FrameRate: Equatable, Sendable {
    public let num: Int
    public let den: Int

    /// Texte rendu par Resolve : « 25.0 », « 23.976 », « 29.97 DF ».
    public init?(resolve text: String) {
        guard let value = Double(text.split(separator: " ").first ?? ""), value >= 1, value < 1000 else { return nil }
        let nominal = Int(value.rounded())
        if abs(value - Double(nominal)) < 0.001 {
            (num, den) = (nominal, 1)
        } else if abs(value - Double(nominal) * 1000 / 1001) < 0.01 {
            (num, den) = (nominal * 1000, 1001)
        } else {
            return nil
        }
    }

    public func frame(at seconds: Double) -> Int { Int((seconds * Double(num) / Double(den)).rounded()) }
    public func seconds(at frame: Int) -> Double { Double(frame) * Double(den) / Double(num) }
}
