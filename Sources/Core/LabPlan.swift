import Foundation

// Le prove da fare sull'iPhone, una alla volta. Ogni scheda risponde alle stesse sei domande
struct LabTest: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
    let minutes: Int
    let frame: String       // che cosa inquadrare
    let place: String       // come mettersi
    let action: String      // che cosa fare
    let expect: String      // che cosa deve fare LUMIO
    let check: String       // che cosa controllare
    let data: String        // che cosa si registra

    var card: [(String, String)] {
        [("Inquadra", frame), ("Mettiti così", place), ("Fai questo", action), ("LUMIO deve", expect), ("Controlla", check), ("Si registra", data)]
    }

    static let all: [LabTest] = [
        LabTest(id: 1, title: "Scatti e file", minutes: 4,
                frame: "Una scena ferma e ben illuminata, con dettagli fini: una libreria, un muro di mattoni, una facciata.",
                place: "Telefono appoggiato e fermo, a 2 o 3 metri. Non in carica. Suoneria accesa e volume a metà.",
                action: "Premi Avvia e non toccare il telefono. Alla fine rispondi alla domanda sul suono.",
                expect: "Fare 5 scatti per ogni formato con l'obiettivo principale, poi altri 2 per il suono.",
                check: "Il telefono resta fluido. Nessuna di queste foto compare in Foto o in Libreria.",
                data: "Tempi di ogni scatto, dimensioni vere, peso dei file, memoria, stato termico."),
        LabTest(id: 2, title: "Altri obiettivi", minutes: 4,
                frame: "La stessa scena della prova 1.",
                place: "Come nella prova 1: telefono appoggiato e fermo.",
                action: "Premi Avvia e aspetta.",
                expect: "Passare 5 volte a ogni obiettivo e scattare con ultra-grandangolo e tele.",
                check: "Durante il cambio l'immagine può fermarsi un attimo. Poi dev'essere nitida.",
                data: "Tempo del cambio, tempi degli scatti, dimensioni e peso."),
        LabTest(id: 3, title: "Avvio di Scatta per me", minutes: 2,
                frame: "Un oggetto ben visibile su un tavolo, con lo sfondo libero.",
                place: "In piedi, a circa un metro, telefono in verticale e fermo.",
                action: "Premi Avvia e tieni inquadrato l'oggetto fino alla fine.",
                expect: "Aprire 5 volte la modalità vera e chiederle una proposta. Si ferma sempre prima di scattare.",
                check: "Nessuna foto scattata.",
                data: "Tempo fino alla prima immagine, tempo fino alla proposta, memoria."),
        LabTest(id: 4, title: "Tempi di analisi", minutes: 3,
                frame: "Una scena con più cose: persone, oggetti, uno sfondo.",
                place: "Telefono appoggiato e fermo.",
                action: "Premi Avvia e aspetta.",
                expect: "Ripetere ogni riconoscimento 10 volte, prima come oggi e poi su immagini più grandi.",
                check: "Il telefono può scaldarsi un po'. L'app non deve bloccarsi.",
                data: "Tempo di ogni rilevatore di Vision, memoria, stato termico."),
        LabTest(id: 5, title: "Riconoscimento", minutes: 30,
                frame: "Nove tipi di soggetto, uno alla volta. Per ognuno servono 10 inquadrature diverse.",
                place: "Come fotograferesti davvero. Cambia distanza, lato e luce.",
                action: "Scegli il tipo, inquadra, premi Prova e rispondi alle domande.",
                expect: "Mostrare che cosa ha trovato e, in arancione, che cosa sceglierebbe.",
                check: "Rispondi per ciò che vedi, anche se il risultato è brutto: serve proprio quello.",
                data: "Le tue risposte e i riconoscimenti. L'immagine non viene salvata."),
        LabTest(id: 6, title: "Dieci minuti", minutes: 21,
                frame: "Una scena qualsiasi, con luce normale.",
                place: "Telefono appoggiato, staccato dalla carica, senza custodia pesante. Batteria sopra il 50%.",
                action: "Fai prima «Solo fotocamera». Lascia raffreddare 15 minuti, poi «Con riconoscimento».",
                expect: "Lavorare 10 minuti senza scattare.",
                check: "Se compare un avviso di calore, segna quanto scotta.",
                data: "Memoria, stato termico, batteria e fotogrammi, ogni 5 secondi."),
        LabTest(id: 7, title: "Sotto carico", minutes: 3,
                frame: "La scena della prova 4.",
                place: "Telefono appoggiato, freddo, non in carica.",
                action: "Premi Avvia e aspetta.",
                expect: "Misurare scatto e riconoscimento a riposo, poi mentre il processore è occupato.",
                check: "L'app può rallentare. Deve tornare normale appena finisce.",
                data: "Gli stessi tempi, prima e durante il carico.")
    ]
}

// Gli obiettivi del progetto. Non sono misure: servono solo per il confronto
struct LabGoal: Equatable, Sendable {
    let test: Int
    let name: String
    let limit: Double
    let unit: LabUnit
    var atLeast = false         // vero: il valore deve essere almeno così grande

    static let all: [LabGoal] = [
        LabGoal(test: 1, name: LabName.ready, limit: 1000, unit: .ms),
        LabGoal(test: 2, name: LabName.lensSettled, limit: 1000, unit: .ms),
        LabGoal(test: 3, name: LabName.firstFrame, limit: 1000, unit: .ms),
        LabGoal(test: 3, name: LabName.proposal, limit: 5000, unit: .ms),
        LabGoal(test: 4, name: LabName.whole, limit: 1000, unit: .ms)
    ]

    func met(_ value: Double) -> Bool { atLeast ? value >= limit : value <= limit }
}

// Ciò che iOS non dice a un'app. Si dichiara, non si indovina
enum LabUnknown {
    static let all: [(String, String)] = [
        ("Temperatura in gradi", "iOS dà alle app solo quattro stati: normale, tiepido, caldo, critico"),
        ("Consumo di LUMIO da sola", "iOS dà solo la carica di tutto il telefono, spesso a scatti del 5%"),
        ("Istante della luce sul sensore", "Si usa l'orario che il sistema scrive nella foto. Non lo si può controllare dall'esterno"),
        ("Tempi di Core ML", "Nel progetto non c'è nessun modello Core ML da misurare"),
        ("Dettaglio reale a 48 MP", "I pixel si contano, il dettaglio si giudica a occhio o con un bersaglio")
    ]
}
