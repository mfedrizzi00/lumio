import SwiftUI

// Comandi della scheda Cornice
struct FramePanel: View {
    @Binding var style: FrameStyle
    let metadata: PhotoMetadata

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            strip {
                Chip(title: "Nessuna", on: !style.enabled) { style.enabled = false }
                ForEach(FrameStyle.Preset.allCases, id: \.self) { preset in
                    Chip(title: preset.rawValue, on: style == style.applying(preset)) {
                        style = style.applying(preset)
                    }
                }
                Chip(title: "Personalizza", on: style.enabled) { style.enabled = true }
            }
            if style.enabled {
                choices("Colore", FrameColor.allCases, $style.color) { $0.rawValue }
                slider("Spessore bordo", $style.side, 0...0.15)
                slider("Bordo inferiore", $style.bottom, 0...0.30)

                TextField("Didascalia", text: $style.caption)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.small))
                    .submitLabel(.done)

                Text("Dati di scatto").eyebrow()
                strip {
                    ForEach(FrameField.allCases, id: \.self) { field in
                        // si offrono solo i dati presenti nel file
                        if metadata.value(field) != nil {
                            Chip(title: field.rawValue, on: style.fields.contains(field)) {
                                if style.fields.remove(field) == nil { style.fields.insert(field) }
                            }
                        }
                    }
                }
                if FrameField.allCases.allSatisfy({ metadata.value($0) == nil }) {
                    Text("Questa foto non contiene dati di scatto")
                        .font(.caption2).foregroundStyle(Color.muted)
                }

                choices("Carattere", FrameFont.allCases, $style.font) { $0.rawValue }
                slider("Dimensione testo", $style.textSize, 0.015...0.06)
                choices("Colore testo", FrameInk.allCases, $style.ink) { $0.rawValue }
                choices("Allineamento", FrameAlign.allCases, $style.align) { $0.rawValue }
            }
        }
    }

    private func strip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }
        }
    }

    private func choices<T: Hashable>(_ title: String, _ all: [T], _ value: Binding<T>,
                                      name: @escaping (T) -> String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).eyebrow()
            strip {
                ForEach(all, id: \.self) { item in
                    Chip(title: name(item), on: value.wrappedValue == item) { value.wrappedValue = item }
                }
            }
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>,
                        _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).eyebrow()
            Slider(value: value, in: range)
        }
    }
}
