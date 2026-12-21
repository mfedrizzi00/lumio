import SwiftUI
import AVFoundation

extension CameraScreen {
    // MARK: pannello Pro

    var proSheet: some View {
        VStack(spacing: 14) {
            Button {
                withAnimation(.spring(duration: 0.3)) { showPanel = false }
            } label: {
                Capsule().fill(Color.gray).frame(width: 40, height: 5).padding(8)
            }
            HStack {
                Button("AUTO") { camera.reset() }
                Spacer()
                tool("Zebra", camera.zebra) { camera.zebra.toggle() }
                Spacer()
                tool("Peaking", camera.peaking) { camera.peaking.toggle() }
                Spacer()
                tool("Istogramma", camera.histogramOn) { camera.histogramOn.toggle() }
                Spacer()
                Button("Coach") { showCoach.toggle() }
                    .foregroundStyle(showCoach ? Color.gold : Color.white)
            }
            .font(.footnote)
            profileRow
            if camera.isVideo {
                videoRow
            } else {
                fusionRow
            }
            ForEach(Control.allCases) { control in
                sliderRow(control)
            }
            if !camera.apertures.isEmpty { apertureRow }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .glass(cornerRadius: 30)
        .padding(.horizontal, 6)
    }

    func tool(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(title) {
            action()
            camera.updateOverlays()
        }
        .foregroundStyle(on ? Color.gold : Color.white)
    }

    func sliderRow(_ control: Control) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(control.rawValue)
                    .foregroundStyle(selected == control ? Color.gold : Color.white)
                Spacer()
                Text(camera.readout[control] ?? "–").monospacedDigit()
            }
            .font(.footnote)
            Slider(value: Binding(
                get: { camera.values[control] ?? camera.positions[control] ?? 0.5 },
                set: {
                    selected = control
                    camera.set(control, to: $0)
                }
            ))
            .tint(Color.gold)
        }
    }

    var profileRow: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                ForEach(Array(profiles.enumerated()), id: \.offset) { index, profile in
                    Text("C\(index + 1) \(profile.name)")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .glassButton(Capsule())
                        .onTapGesture { camera.apply(profile) }
                        .onLongPressGesture {
                            profiles[index] = camera.currentProfile(name: profile.name)
                            Profile.save(profiles)
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        }
                }
            }
            Text("Tieni premuto per salvare le impostazioni attuali")
                .font(.caption2).foregroundStyle(.gray)
        }
    }

    var fusionRow: some View {
        HStack(spacing: 24) {
            Button("HDR") { startFusion(.hdr) }
            Button("Focus stacking") { startFusion(.focus) }
        }
        .font(.footnote.bold())
        .foregroundStyle(Color.gold)
    }

    func startFusion(_ kind: Fusion.Kind) {
        withAnimation { showPanel = false }
        camera.fuse(kind)
    }

    var videoRow: some View {
        HStack(spacing: 24) {
            Button("\(camera.fps) fps") {
                guard !camera.rates.isEmpty else { return }
                let i = camera.rates.firstIndex(of: camera.fps) ?? 0
                camera.fps = camera.rates[(i + 1) % camera.rates.count]
                camera.updateVideo()
            }
            Button("Stabilizzazione") {
                camera.stabilized.toggle()
                camera.updateVideo()
            }
            .foregroundStyle(camera.stabilized ? Color.gold : Color.white)
        }
        .font(.footnote)
        .disabled(camera.recording)
    }

    var apertureRow: some View {
        HStack(spacing: 14) {
            Text("Apertura").foregroundStyle(.gray)
            ForEach(camera.apertures, id: \.self) { stop in
                Button(String(format: "ƒ/%.1f", Double(stop))) { camera.setAperture(stop) }
                    .foregroundStyle(camera.aperture == stop ? Color.gold : Color.white)
            }
        }
        .font(.footnote)
    }
}
