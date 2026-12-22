import Foundation

struct CoachResult {
    var subject: CGPoint?   // coordinate 0...1, origine in basso a sinistra
    var brightness: Double  // 0...1
    var hasFace: Bool
    var scene: String
}

struct Advice: Equatable {
    enum Action: Equatable {
        case ev(Double)
        case aperture(Float)
    }
    var title: String
    var why: String
    var action: Action?

    // Inclinazione rispetto all'orizzontale o verticale più vicina
    static func tilt(_ roll: Double) -> Double {
        roll - (roll / 90).rounded() * 90
    }

    // Un solo consiglio alla volta, in ordine di importanza. Sono regole fisse, non AI
    static func next(for result: CoachResult, roll: Double, levelVisible: Bool,
                     apertures: [Float], aperture: Float?, composition: Bool = true) -> Advice? {
        if result.brightness < 0.15 {
            return Advice(title: "Poca luce", why: "La scena è scura: con più EV si vedono meglio i dettagli, con un po' di rumore in più. Tieni fermo il telefono.", action: .ev(1))
        }
        if result.brightness > 0.85 {
            return Advice(title: "Troppo chiaro", why: "Le zone chiare rischiano di diventare bianche e senza dettaglio. Meglio scurire un po'.", action: .ev(-1))
        }
        let slope = abs(tilt(roll))
        if levelVisible && slope > 2 && slope < 20 {
            return Advice(title: "Raddrizza il telefono", why: "Un orizzonte storto si nota subito. Ruota finché la linea diventa dorata.", action: nil)
        }
        // I consigli di composizione valgono solo in verticale
        // con LUMIO DIRECT acceso la composizione la guida lui
        if composition, abs(roll) < 45, let p = result.subject {
            let targets: [CGFloat] = [1.0 / 3, 0.5, 2.0 / 3]
            let dx = targets.min { abs($0 - p.x) < abs($1 - p.x) }! - p.x
            let dy = targets.min { abs($0 - p.y) < abs($1 - p.y) }! - p.y
            let why = "Il soggetto è vicino al bordo. Su una linea dei terzi l'immagine risulta più equilibrata."
            if p.x < 0.25 || p.x > 0.75 {
                return Advice(title: dx > 0 ? "Inquadra più a sinistra" : "Inquadra più a destra", why: why, action: nil)
            }
            if p.y < 0.25 || p.y > 0.75 {
                return Advice(title: dy > 0 ? "Inquadra più in basso" : "Inquadra più in alto", why: why, action: nil)
            }
        }
        if let wide = apertures.min(), let narrow = apertures.max() {
            if result.hasFace && aperture != wide {
                return Advice(title: String(format: "Sfoca lo sfondo: ƒ/%.1f", Double(wide)), why: "Un'apertura ampia (numero ƒ piccolo) stacca la persona dallo sfondo.", action: .aperture(wide))
            }
            if result.scene == "Paesaggio" && aperture != narrow {
                return Advice(title: String(format: "Più nitidezza: ƒ/%.1f", Double(narrow)), why: "Chiudendo il diaframma aumenta la zona a fuoco, utile nei paesaggi.", action: .aperture(narrow))
            }
        }
        return nil
    }
}
