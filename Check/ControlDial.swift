import SwiftUI

// Valori sotto il mirino
struct ValueStrip: View {
    @ObservedObject var camera: CameraModel
    @Binding var openControl: Control?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(camera.mode.controls(camera.controls)) { control in
                Button {
                    Haptics.tap()
                    withAnimation(.lumio) { openControl = openControl == control ? nil : control }
                } label: {
                    VStack(spacing: 4) {
                        Text(short(control))
                            .eyebrow(camera.values[control] != nil ? .gold : .muted)
                        Text(camera.readout[control] ?? "–")
                            .font(.system(size: 14, weight: .regular).monospacedDigit())
                            .foregroundStyle(openControl == control ? Color.gold : Color.white)
                        Circle().fill(openControl == control ? Color.gold : Color.clear)
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(control.rawValue) \(camera.readout[control] ?? "")")
            }
        }
        .padding(.horizontal, 8)
    }

    private func short(_ control: Control) -> String {
        switch control {
        case .shutter: return "S"
        case .focus: return "MF"
        default: return control.rawValue
        }
    }
}

// Ghiera per regolare un valore
struct DialPanel: View {
    @ObservedObject var camera: CameraModel
    let control: Control
    @AppStorage("magnify") private var magnify = true

    private func ticks(for control: Control) -> Int {
        switch control {
        case .ev: return 18        // terzi di stop
        case .shutter: return 60
        case .iso, .focus: return 50
        case .wb: return 55        // passi di 100 K
        case .aperture: return 40
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(control == .aperture ? "ƒ variabile" : control.rawValue).eyebrow()
                Spacer()
                Text(camera.readout[control] ?? "–")
                    .font(.system(size: 20, weight: .light).monospacedDigit())
                    .foregroundStyle(Color.gold)
                Spacer()
                if control == .focus {
                    Chip(title: "Lente", on: magnify) { magnify.toggle() }
                }
                Chip(title: "Auto", on: camera.values[control] == nil) { camera.setAuto(control) }
            }
            Dial(value: camera.values[control] ?? camera.positions[control] ?? 0.5,
                 ticks: ticks(for: control)) { camera.set(control, to: $0) }
                .id(control)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glass(cornerRadius: Radius.medium)
    }
}
