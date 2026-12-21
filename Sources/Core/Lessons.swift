import Foundation

// Mini-lezioni: testo, domanda e una prova da fare con la fotocamera
struct Lesson: Identifiable, Equatable {
    enum Exercise: Equatable { case compensate, fastShutter, highISO, whiteBalance, manualFocus, thirds }
    var id: String
    var title: String
    var text: String
    var question: String
    var answers: [String]
    var correct: Int
    var explanation: String
    var task: String
    var exercise: Exercise

    // La prova si controlla sui valori veri della fotocamera
    func isDone(_ c: ShotContext) -> Bool {
        switch exercise {
        case .compensate: return abs(c.ev) >= 0.6 && !c.manualExposure
        case .fastShutter: return c.manualExposure && (c.seconds ?? 1) <= 1.0 / 450
        case .highISO: return c.manualExposure && (c.iso ?? 0) >= 800
        case .whiteBalance: return c.manualWhiteBalance
        case .manualFocus: return c.manualFocus
        case .thirds:
            guard let box = c.subject else { return false }
            let thirds = [1.0 / 3, 2.0 / 3]
            return thirds.contains { abs($0 - box.midX) < 0.07 } && thirds.contains { abs($0 - box.midY) < 0.1 }
        }
    }

    static let all: [Lesson] = [
        Lesson(id: "exposure", title: "Esposizione",
            text: "È quanta luce finisce nella foto. Il telefono sceglie da solo, ma con l'EV puoi dirgli di schiarire o scurire. Ogni +1 raddoppia la luce, ogni −1 la dimezza.",
            question: "La neve viene grigia. Cosa fai?", answers: ["Alzo l'EV", "Abbasso l'EV", "Cambio obiettivo"], correct: 0,
            explanation: "L'esposimetro tende al grigio medio: su una scena molto chiara bisogna alzare l'EV.",
            task: "Porta l'EV almeno a +0,6 o −0,6 e guarda cosa cambia", exercise: .compensate),
        Lesson(id: "shutter", title: "Tempo di scatto",
            text: "È quanto resta aperto l'otturatore. Breve (1/500) ferma il movimento. Lungo (1/15) raccoglie più luce ma rischia il mosso.",
            question: "Per fermare un cane che corre scegli…", answers: ["1/30", "1/1000", "1 secondo"], correct: 1,
            explanation: "Più il soggetto è veloce, più il tempo deve essere breve.",
            task: "Scegli un tempo di 1/500 o più veloce", exercise: .fastShutter),
        Lesson(id: "iso", title: "ISO",
            text: "È l'amplificazione del segnale. ISO bassi danno foto pulite; ISO alti schiariscono ma aggiungono grana e tolgono dettaglio.",
            question: "Hai un treppiede e una scena ferma al buio. Meglio…", answers: ["ISO alti", "ISO bassi e tempo lungo", "Il flash sempre"], correct: 1,
            explanation: "Se niente si muove puoi allungare il tempo e tenere gli ISO bassi.",
            task: "Metti ISO ad almeno 800 e osserva la grana", exercise: .highISO),
        Lesson(id: "wb", title: "Bilanciamento del bianco",
            text: "La luce ha un colore: calda quella delle lampadine, fredda quella dell'ombra. Il WB la compensa. In Kelvin, alzando il valore l'immagine si scalda.",
            question: "Una foto all'ombra è troppo blu. Cosa fai?", answers: ["Alzo i Kelvin", "Abbasso i Kelvin", "Alzo gli ISO"], correct: 0,
            explanation: "Con un valore più alto la fotocamera compensa una luce più fredda, scaldando l'immagine.",
            task: "Imposta il WB a mano", exercise: .whiteBalance),
        Lesson(id: "focus", title: "Messa a fuoco",
            text: "L'autofocus sceglie un punto, e toccando lo schermo lo scegli tu. Con il fuoco manuale decidi la distanza: utile attraverso reti, vetri o erba.",
            question: "Fotografi un animale dietro una rete. Meglio…", answers: ["Autofocus e basta", "Fuoco manuale", "Zoom al massimo"], correct: 1,
            explanation: "L'autofocus tende ad agganciare la rete: a mano metti a fuoco oltre.",
            task: "Regola il fuoco con la ghiera MF", exercise: .manualFocus),
        Lesson(id: "thirds", title: "Composizione",
            text: "Immagina l'inquadratura divisa in tre in orizzontale e in verticale. Il soggetto su un incrocio dà respiro e guida l'occhio.",
            question: "In un paesaggio con un bel cielo, l'orizzonte va…", answers: ["A metà esatta", "Sul terzo basso", "Sul bordo"], correct: 1,
            explanation: "Lasciando due terzi al cielo gli dai il ruolo principale.",
            task: "Metti il soggetto su un incrocio dei terzi", exercise: .thirds)
    ]
}
