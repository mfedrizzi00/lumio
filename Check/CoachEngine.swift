import Foundation

// Il coach: misure in ingresso, osservazioni in uscita. Regole fisse, nessun valore inventato

enum CoachLevel: String, CaseIterable {
    case beginner = "Principiante", intermediate = "Intermedio", expert = "Esperto"
}

enum Certainty: String {
    case sure = "Sicuro", probable = "Probabile", unsure = "Non sono sicuro"
}

enum CoachArea: String {
    case scene = "Scena", exposure = "Esposizione", motion = "Mosso", focus = "Fuoco"
    case color = "Bianco", composition = "Composizione"
}

enum CoachChange: Equatable {
    case ev(Float)
    case exposure(seconds: Double, iso: Float)
    case kelvin(Float)
    case focus(x: Double, y: Double)
    case aperture(Float)
}

struct Finding: Equatable, Identifiable {
    var id: String
    var area: CoachArea
    var title: String       // cosa fare
    var simple: String      // in parole semplici
    var why: String         // il motivo, con i termini giusti
    var values: String      // la misura che lo giustifica
    var certainty: Certainty
    var change: CoachChange?
}

struct ShotContext {
    var scene = ""
    var sceneConfidence = 0.0
    var hasFace = false
    var subject: Box?
    var stats = FrameStats()
    var shake = 0.0          // rotazione del telefono, rad/s
    var movement = 0.0       // cambiamento dell'immagine 0...1
    var tilt: Double?        // gradi, nil se la livella non è affidabile
    var iso: Float?
    var seconds: Double?
    var focal = 24.0         // equivalente 35 mm
    var kelvin: Float?
    var ev: Float = 0
    var manualExposure = false
    var manualFocus = false
    var manualWhiteBalance = false
    var controls: Set<Control> = []
    var isoRange: ClosedRange<Float> = 25...6400
    var shutterRange: ClosedRange<Double> = 0.0001...1
    var apertures: [Float] = []
    var aperture: Float?
}

enum CoachEngine {
    static func analyze(_ c: ShotContext) -> [Finding] {
        var found: [Finding] = []
        let s = c.stats

        // MARK: esposizione
        var wantedEV: Float = 0
        let night = c.scene == "Notte"
        if s.clipped > 0.04 {
            wantedEV = -0.7
            found.append(Finding(id: "highlights", area: .exposure, title: "Scurisci un po'",
                simple: "Ci sono zone bianche dove si perdono i dettagli.",
                why: "Le luci bruciate non si recuperano: meglio esporre per le zone chiare.",
                values: "Luci bruciate \(percent(s.clipped))",
                certainty: s.clipped > 0.1 ? .sure : .probable, change: nil))
        } else if c.hasFace && s.backgroundLight - s.subjectLight > 0.2 {
            wantedEV = 1
            found.append(Finding(id: "backlight", area: .exposure, title: "Schiarisci il viso",
                simple: "La luce arriva da dietro e il viso resta scuro.",
                why: "In controluce l'esposimetro tiene conto dello sfondo. Alza l'EV o gira il soggetto verso la luce.",
                values: "Soggetto \(percent(s.subjectLight)) · sfondo \(percent(s.backgroundLight))",
                certainty: .probable, change: nil))
        } else if s.mean < 0.2 && s.crushed > 0.2 {
            wantedEV = night ? 0 : 1
            found.append(Finding(id: "dark", area: .exposure,
                title: night ? "Scena notturna" : "Schiarisci",
                simple: night ? "È buio: le ombre nere possono anche starci." : "La foto è troppo scura.",
                why: night ? "Non so se vuoi l'atmosfera buia o più dettaglio: decidi tu. Appoggia il telefono."
                           : "Più EV fa vedere i dettagli nelle ombre, con un po' più di rumore.",
                values: "Ombre chiuse \(percent(s.crushed))",
                certainty: night ? .unsure : .probable, change: nil))
        }

        // MARK: mosso, tempo e ISO
        let safe = 1 / max(30, c.focal)
        let moving = c.shake < 0.05 && c.movement > 0.06
        let shaking = c.shake > 0.12
        var target: Double?
        if let seconds = c.seconds {
            let soft = s.texture >= 40 && s.sharpFrame < 0.1
            if moving && seconds > 1.0 / 300 {
                target = 1.0 / 500
                found.append(Finding(id: "moving", area: .motion, title: "Tempo più veloce",
                    simple: "Qualcosa si muove e può venire mosso.",
                    why: "Per fermare un soggetto in movimento serve circa 1/500 s. L'ISO sale per compensare.",
                    values: "Tempo ora \(Exposure.shutterLabel(seconds))", certainty: .probable, change: nil))
            } else if seconds > safe * 1.2 && (shaking || soft) {
                target = safe / 2
                found.append(Finding(id: "shake", area: .motion, title: "Rischio di mosso",
                    simple: "Il telefono trema: tienilo fermo o appoggialo.",
                    why: "Con \(Int(c.focal)) mm servono tempi più brevi di \(Exposure.shutterLabel(safe)) s a mano libera.",
                    values: "Tempo ora \(Exposure.shutterLabel(seconds))",
                    certainty: shaking ? .probable : .unsure, change: nil))
            } else if let iso = c.iso, iso > 1600, !shaking, !moving, seconds < 1.0 / 60 {
                target = 1.0 / 60
                found.append(Finding(id: "noise", area: .exposure, title: "Abbassa gli ISO",
                    simple: "La foto rischia di venire granulosa.",
                    why: "Sei fermo e il soggetto pure: puoi usare un tempo più lungo e ISO più bassi.",
                    values: "ISO ora \(Int(iso))", certainty: .probable, change: nil))
            }
        }
        // il cambio di tempo porta con sé anche la correzione di luminosità
        if let target, let seconds = c.seconds, let iso = c.iso,
           c.controls.contains(.iso), c.controls.contains(.shutter),
           let i = found.firstIndex(where: { ["moving", "shake", "noise"].contains($0.id) }) {
            let time = Exposure.clamp(target, c.shutterRange.lowerBound, c.shutterRange.upperBound)
            let needed = iso * Float(seconds / time) * pow(2, wantedEV)
            let value = Exposure.clamp(needed, c.isoRange.lowerBound, c.isoRange.upperBound)
            found[i].change = .exposure(seconds: time, iso: value)
            if needed > 3200 { found[i].why += " Attenzione: con questi ISO ci sarà rumore." }
        } else if wantedEV != 0,
                  let i = found.firstIndex(where: { ["highlights", "backlight", "dark"].contains($0.id) }) {
            if !c.manualExposure && c.controls.contains(.ev) {
                found[i].change = .ev(Exposure.clamp(c.ev + wantedEV, -3, 3))
            } else if let seconds = c.seconds, let iso = c.iso, c.controls.contains(.iso) {
                // in manuale l'EV non agisce: si cambia la sensibilità
                let value = Exposure.clamp(iso * pow(2, wantedEV), c.isoRange.lowerBound, c.isoRange.upperBound)
                found[i].change = .exposure(seconds: seconds, iso: value)
            }
        }

        // MARK: fuoco
        if s.texture < 30 {
            found.append(Finding(id: "focus-unknown", area: .focus, title: "Fuoco non valutabile",
                simple: "Non riesco a capire se è a fuoco.",
                why: "La zona del soggetto ha pochi dettagli o poco contrasto.",
                values: "Contrasto \(Int(s.texture))", certainty: .unsure, change: nil))
        } else if s.sharpSubject < 0.1 {
            let elsewhere = s.sharpFrame > s.sharpSubject * 2 && s.sharpFrame > 0.14
            var change: CoachChange?
            if let box = c.subject, c.controls.contains(.focus) { change = .focus(x: box.midX, y: box.midY) }
            found.append(Finding(id: "focus", area: .focus,
                title: elsewhere ? "Il fuoco è altrove" : "Immagine morbida",
                simple: "Tocca il soggetto per metterlo a fuoco.",
                why: elsewhere ? "Un'altra zona è più nitida del soggetto."
                               : "Non trovo bordi netti: fuoco, mosso o lente sporca.",
                values: "Nitidezza \(percent(s.sharpSubject))",
                certainty: elsewhere ? .probable : .unsure, change: change))
        }

        // MARK: bilanciamento del bianco
        if abs(s.cast) > 9 {
            let warm = s.cast > 0
            if c.scene == "Tramonto" || s.neutralShare < 0.12 {
                found.append(Finding(id: "color-unknown", area: .color,
                    title: warm ? "Colori caldi" : "Colori freddi",
                    simple: "Non so se la dominante è voluta.",
                    why: "Con pochi grigi o al tramonto il colore della luce può essere quello giusto.",
                    values: "Grigi nell'immagine \(percent(s.neutralShare))", certainty: .unsure, change: nil))
            } else {
                var change: CoachChange?
                if let kelvin = c.kelvin, c.controls.contains(.wb) {
                    change = .kelvin(Exposure.clamp(kelvin + (warm ? -500 : 500), 2500, 8000))
                }
                found.append(Finding(id: "color", area: .color,
                    title: warm ? "Raffredda il bianco" : "Scalda il bianco",
                    simple: warm ? "I bianchi tirano all'arancione." : "I bianchi tirano al blu.",
                    why: "Il bilanciamento del bianco deve corrispondere al colore della luce.",
                    values: "Dominante \(Int(s.cast)) sulle zone neutre", certainty: .probable, change: change))
            }
        }

        // MARK: composizione
        if let tilt = c.tilt, abs(tilt) > 2, abs(tilt) < 20 {
            found.append(Finding(id: "tilt", area: .composition, title: "Raddrizza il telefono",
                simple: "L'orizzonte è storto.",
                why: "Un orizzonte inclinato si nota subito, soprattutto nei paesaggi.",
                values: "Inclinazione \(Int(abs(tilt).rounded()))°", certainty: .sure, change: nil))
        }
        if let box = c.subject {
            if box.area < 0.025 {
                found.append(Finding(id: "small", area: .composition, title: "Avvicinati o ingrandisci",
                    simple: "Il soggetto è molto piccolo.",
                    why: "Un soggetto che occupa più spazio si legge meglio. Ignora se è voluto.",
                    values: "Occupa \(percent(box.area))", certainty: .probable, change: nil))
            }
            let touches = box.x < 0.01 || box.y < 0.01 || box.x + box.width > 0.99 || box.y + box.height > 0.99
            if touches && box.area < 0.6 {
                found.append(Finding(id: "cut", area: .composition, title: "Soggetto al bordo",
                    simple: "Forse è tagliato: allarga l'inquadratura.",
                    why: "Il riquadro del soggetto tocca il margine.",
                    values: "", certainty: .probable, change: nil))
            } else if box.midX < 0.22 || box.midX > 0.78 || box.midY < 0.2 || box.midY > 0.8 {
                found.append(Finding(id: "thirds", area: .composition, title: "Avvicina il soggetto ai terzi",
                    simple: "Il soggetto è molto decentrato.",
                    why: "Su una linea dei terzi l'immagine risulta più equilibrata.",
                    values: "", certainty: .probable, change: nil))
            }
        }

        // MARK: apertura
        if let wide = c.apertures.min(), let narrow = c.apertures.max(), !c.manualExposure {
            if c.hasFace && c.aperture != wide {
                found.append(Finding(id: "aperture-wide", area: .composition,
                    title: "Sfoca lo sfondo", simple: "La persona si stacca meglio dallo sfondo.",
                    why: "Un'apertura ampia (numero ƒ piccolo) riduce la zona a fuoco.",
                    values: String(format: "ƒ/%.1f", Double(wide)), certainty: .probable, change: .aperture(wide)))
            } else if c.scene == "Paesaggio" && c.aperture != narrow && c.stats.mean > 0.3 {
                found.append(Finding(id: "aperture-narrow", area: .composition,
                    title: "Più nitidezza ovunque", simple: "Nei paesaggi conviene avere tutto a fuoco.",
                    why: "Chiudendo il diaframma aumenta la profondità di campo.",
                    values: String(format: "ƒ/%.1f", Double(narrow)), certainty: .probable, change: .aperture(narrow)))
            }
        }
        return found
    }

    static func sceneText(_ name: String, confidence: Double) -> String {
        if name.isEmpty { return "Scena non riconosciuta" }
        return confidence >= 0.6 ? name : "Forse: \(name)"
    }

    // Cosa mostrare a ciascun livello
    static func visible(_ all: [Finding], level: CoachLevel) -> [Finding] {
        let certain = all.sorted { rank($0) < rank($1) }
        switch level {
        case .beginner: return Array(certain.filter { $0.certainty != .unsure }.prefix(1))
        case .intermediate: return Array(certain.prefix(3))
        case .expert: return certain
        }
    }

    private static func rank(_ f: Finding) -> Int {
        let areas: [CoachArea] = [.exposure, .motion, .focus, .color, .composition, .scene]
        return (f.certainty == .unsure ? 100 : 0) + (areas.firstIndex(of: f.area) ?? 9)
    }

    // "EV +0,0 → −0,7"
    static func describe(_ change: CoachChange, context c: ShotContext) -> String {
        switch change {
        case .ev(let value):
            return String(format: "EV %+.1f → %+.1f", Double(c.ev), Double(value))
        case .exposure(let seconds, let iso):
            let old = c.seconds.map { Exposure.shutterLabel($0) } ?? "auto"
            return "Tempo \(old) → \(Exposure.shutterLabel(seconds)) · ISO \(c.iso.map { String(Int($0)) } ?? "auto") → \(Int(iso))"
        case .kelvin(let value):
            return "WB \(c.kelvin.map { String(Int($0)) } ?? "auto") → \(Int(value)) K"
        case .focus:
            return "Fuoco sul soggetto"
        case .aperture(let value):
            return String(format: "Apertura → ƒ/%.1f", Double(value))
        }
    }

    // Se si cambiano tempo e ISO, l'EV non avrebbe effetto
    static func combined(_ findings: [Finding]) -> [CoachChange] {
        let changes = findings.filter { $0.certainty != .unsure }.compactMap { $0.change }
        let manual = changes.contains { if case .exposure = $0 { return true } else { return false } }
        // con tempo e ISO fissati, anche cambiare apertura sfalserebbe la luminosità
        return changes.filter {
            switch $0 {
            case .ev, .aperture: return !manual
            default: return true
            }
        }
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
}
