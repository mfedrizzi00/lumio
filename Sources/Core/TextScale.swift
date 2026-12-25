import Foundation

// I testi di LUMIO seguono la dimensione scelta in iOS, fino a un terzo in più: oltre, le barre non ci starebbero.
// Con la dimensione normale, o più piccola, restano come sono
enum TextScale {
    static let most = 1.3
    static func size(_ base: Double, factor: Double) -> Double { base * min(max(factor.isFinite ? factor : 1, 1), most) }
}
