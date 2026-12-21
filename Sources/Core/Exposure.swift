import Foundation

// Conversioni tra posizione del cursore (0...1) e valori della fotocamera
enum Exposure {
    static func clamp<T: Comparable>(_ value: T, _ low: T, _ high: T) -> T {
        max(low, min(high, value))
    }

    static func ev(at position: Double) -> Float { Float(clamp(position, 0, 1) * 6 - 3) }
    static func position(ev: Float) -> Double { clamp((Double(ev) + 3) / 6, 0, 1) }

    static func iso(at position: Double, min low: Float, max high: Float) -> Float {
        clamp(low * pow(high / low, Float(position)), low, high)
    }

    static func position(iso: Float, min low: Float, max high: Float) -> Double {
        guard low > 0, high > low else { return 0 }
        return clamp(Double(log(iso / low) / log(high / low)), 0, 1)
    }

    static func seconds(at position: Double, min low: Double, max high: Double) -> Double {
        clamp(low * pow(high / low, position), low, high)
    }

    static func position(seconds: Double, min low: Double, max high: Double) -> Double {
        guard low > 0, high > low, seconds > 0 else { return 0 }
        return clamp(log(seconds / low) / log(high / low), 0, 1)
    }

    // apertura variabile: la ghiera scorre per stop, non per numero ƒ
    static func aperture(at position: Double, min low: Float, max high: Float) -> Float {
        let value = low * pow(high / low, Float(clamp(position, 0, 1)))
        return clamp((value * 100).rounded() / 100, low, high)
    }

    static func position(aperture: Float, min low: Float, max high: Float) -> Double {
        guard low > 0, high > low, aperture > 0 else { return 0 }
        return clamp(Double(log(aperture / low) / log(high / low)), 0, 1)
    }

    static func kelvin(at position: Double) -> Float { Float(2500 + clamp(position, 0, 1) * 5500) }
    static func position(kelvin: Float) -> Double { clamp((Double(kelvin) - 2500) / 5500, 0, 1) }

    static func shutterLabel(_ seconds: Double) -> String {
        guard seconds > 0 else { return "–" }
        return seconds < 0.5 ? "1/\(Int((1 / seconds).rounded()))" : String(format: "%.1f s", seconds)
    }

    // ISO che mantiene la stessa luminosità quando cambia il tempo
    static func iso(keeping current: Float, from old: Double, to new: Double,
                    min low: Float, max high: Float) -> Float {
        guard new > 0 else { return current }
        return clamp(current * Float(old / new), low, high)
    }
}
