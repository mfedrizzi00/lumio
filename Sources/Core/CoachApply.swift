import Foundation

// Come un consiglio del coach modifica le impostazioni
extension ManualSettings {
    func applying(_ changes: [CoachChange]) -> ManualSettings {
        var new = self
        for change in changes {
            switch change {
            case .ev(let value):
                // l'EV agisce solo con l'esposizione automatica
                new.iso = nil
                new.shutter = nil
                new.ev = value
            case .exposure(let seconds, let iso):
                new.shutter = seconds
                new.iso = iso
            case .kelvin(let value): new.kelvin = value
            case .aperture(let value): new.aperture = value
            case .focus: new.focus = nil     // autofocus sul punto indicato
            }
        }
        return new
    }
}

enum CoachApply {
    // Punto da mettere a fuoco, convertito dallo schermo verticale alle coordinate del sensore
    static func sensorFocusPoint(_ changes: [CoachChange]) -> (x: Double, y: Double)? {
        for change in changes {
            if case .focus(let x, let y) = change { return (y, 1 - x) }
        }
        return nil
    }
}
