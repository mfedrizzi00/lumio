import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Un solo posto decide se l'IA sul telefono può guardare una foto.
// L'analisi delle immagini di Foundation Models esiste da iOS 27
enum AppleAI {
    // nil = utilizzabile, altrimenti il motivo per cui non lo è
    static var problem: String? {
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available: break
            case .unavailable(.deviceNotEligible): return "telefono non compatibile con Apple Intelligence"
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence è spenta nelle Impostazioni"
            case .unavailable(.modelNotReady): return "il modello non è ancora scaricato"
            case .unavailable: return "Apple Intelligence non disponibile"
            }
            guard model.capabilities.contains(.vision) else { return "il modello di questo telefono non legge le immagini" }
            guard model.supportsLocale(Locale(identifier: "it_IT")) else { return "il modello non supporta l'italiano" }
            return nil
        }
        return "per analizzare le immagini serve iOS 27"
        #else
        return "app compilata senza l'analisi delle immagini"
        #endif
    }
}
