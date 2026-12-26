import Foundation

// Il rapporto: separa sempre misurato, stimato, obiettivi e non verificabile
enum LabReport {
    struct Line: Equatable, Sendable { var group: String, name: String, unit: LabUnit, stats: LabStats }

    // gruppi e nomi nell'ordine in cui sono comparsi
    static func lines(_ values: [LabValue]) -> [Line] {
        struct Key: Hashable { var group: String, name: String, unit: LabUnit }
        var order: [Key] = [], bag: [Key: [Double]] = [:]
        for v in values where v.origin == .measured {
            guard let n = v.value else { continue }
            let k = Key(group: v.group, name: v.name, unit: v.unit)
            if bag[k] == nil { order.append(k) }
            bag[k, default: []].append(n)
        }
        return order.compactMap { k in LabStats(bag[k] ?? []).map { Line(group: k.group, name: k.name, unit: k.unit, stats: $0) } }
    }

    static func number(_ v: Double, _ unit: LabUnit) -> String {
        let digits = unit == .mb ? 1 : unit == .ms && abs(v) < 10 ? 1 : 0
        let scale = digits == 1 ? 10.0 : 1.0
        var r = (v * scale).rounded() / scale
        if r == 0 { r = 0 }         // niente «-0»
        let body = digits == 1 ? String(r).replacingOccurrences(of: ".", with: ",") : String(Int(r))
        return unit == .count ? body : body + " " + unit.rawValue
    }

    static func text(_ line: Line) -> String {
        let s = line.stats
        guard s.count > 1 else { return "\(line.name): \(number(s.median, line.unit)) (1 prova)" }
        if s.low == s.high { return "\(line.name): \(number(s.median, line.unit)) (\(s.count) prove uguali)" }
        return "\(line.name): \(number(s.median, line.unit)) (da \(number(s.low, line.unit)) a \(number(s.high, line.unit)), \(s.count) prove)"
    }

    // Il confronto con gli obiettivi: solo dove c'è una misura
    static func goals(_ values: [LabValue], test: Int) -> [String] {
        let found = lines(values.filter { $0.test == test })
        return LabGoal.all.filter { $0.test == test }.flatMap { g -> [String] in
            let mine = found.filter { $0.name == g.name }
            guard !mine.isEmpty else { return ["\(g.name): obiettivo \(number(g.limit, g.unit)), non ancora misurato"] }
            return mine.map { l in
                let what = (l.group.isEmpty ? "" : l.group + " · ") + g.name
                return "\(what): \(number(l.stats.median, l.unit)) contro \(number(g.limit, g.unit)), " + (g.met(l.stats.median) ? "raggiunto" : "non raggiunto")
            }
        }
    }

    static func section(_ test: LabTest, _ values: [LabValue]) -> [String] {
        let mine = values.filter { $0.test == test.id }
        guard !mine.isEmpty else { return ["## \(test.id). \(test.title)", "Non ancora fatta.", ""] }
        let runs = Set(mine.map { $0.run }).count
        var out = ["## \(test.id). \(test.title)", runs == 1 ? "Eseguita una volta." : "Eseguita \(runs) volte.", ""]
        var last = ""
        out.append("MISURATI")
        for l in lines(mine) {
            if l.group != last {
                last = l.group
                if !l.group.isEmpty { out.append("[\(l.group)]") }
            }
            out.append("- " + text(l))
        }
        if test.id == 5 { out += recognition(mine) }
        for origin in [LabOrigin.estimated, .unavailable] {
            let some = mine.filter { $0.origin == origin }
            guard !some.isEmpty else { continue }
            out += ["", origin == .estimated ? "STIMATI" : "NON VERIFICABILI"]
            for v in some { out.append("- " + describe(v)) }
        }
        let notes = mine.filter { $0.origin == .measured && $0.value == nil && $0.name != LabTrial.answer }
        if !notes.isEmpty {
            out += ["", "OSSERVAZIONI"]
            var seen: Set<String> = []
            for v in notes where seen.insert(describe(v)).inserted { out.append("- " + describe(v)) }
        }
        let compared = goals(mine, test: test.id)
        if !compared.isEmpty { out += ["", "CONFRONTO CON GLI OBIETTIVI"] + compared.map { "- " + $0 } }
        return out + [""]
    }

    private static func describe(_ v: LabValue) -> String {
        let what = [v.group, v.name].filter { !$0.isEmpty }.joined(separator: " · ")
        return what + ": " + (v.text ?? v.value.map { number($0, v.unit) } ?? "nessun valore")
    }

    static func recognition(_ values: [LabValue]) -> [String] {
        let trials = values.compactMap { LabTrial($0) }
        guard !trials.isEmpty else { return [] }
        return LabCategory.allCases.map { c in
            let t = LabTally(trials.filter { $0.category == c })
            guard t.trials > 0, let r = LabTally.range(t.found, of: t.trials) else { return "- \(c.rawValue): nessuna prova" }
            return "- \(c.rawValue): trovato \(t.found) su \(t.trials) (tra \(r.low) e \(r.high)%), in parte \(t.partly), scelto \(t.chosen), nome giusto \(t.right), nome sbagliato \(t.wrong)"
        }
    }

    static func full(_ values: [LabValue], device: String, system: String, app: String, made: String) -> String {
        var out = ["# LUMIO · Rapporto delle misure", "", "\(device) · iOS \(system) · LUMIO \(app)", "Creato il \(made)", "",
                   "Ogni valore è la mediana. Tra parentesi: minimo, massimo e numero di prove.", ""]
        for t in LabTest.all { out += section(t, values) }
        out += ["## Che cosa iOS non permette di misurare"] + LabUnknown.all.map { "- \($0.0): \($0.1)" }
        return out.joined(separator: "\n") + "\n"
    }
}
