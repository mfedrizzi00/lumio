import SwiftUI

// Strumenti che non servono a ogni scatto
extension CameraScreen {
    var toolsSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            Capsule().fill(Color.hairline).frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)

            section("Aiuti nel mirino") {
                Chip(title: "Griglia", on: showGrid) { showGrid.toggle() }
                Chip(title: "Zebra", on: camera.zebra) {
                    camera.zebra.toggle()
                    camera.updateOverlays()
                }
                Chip(title: "Peaking", on: camera.peaking) {
                    camera.peaking.toggle()
                    camera.updateOverlays()
                }
                Chip(title: "Istogramma", on: camera.histogramOn) {
                    camera.histogramOn.toggle()
                    camera.updateOverlays()
                }
                Chip(title: "Consigli", on: showCoach) { showCoach.toggle() }
            }

            if camera.isVideo {
                section("Video") {
                    ForEach(camera.rates, id: \.self) { rate in
                        Chip(title: "\(rate) fps", on: camera.fps == rate) {
                            camera.fps = rate
                            camera.updateVideo()
                        }
                    }
                    Chip(title: "Stabilizzazione", on: camera.stabilized) {
                        camera.stabilized.toggle()
                        camera.updateVideo()
                    }
                }
            } else {
                section("Più scatti in uno") {
                    Chip(title: "HDR") { startFusion(.hdr) }
                    Chip(title: "Focus stacking") { startFusion(.focus) }
                }
            }

            if !camera.apertures.isEmpty {
                section("Apertura") {
                    ForEach(camera.apertures, id: \.self) { stop in
                        Chip(title: String(format: "ƒ/%.1f", Double(stop)), on: camera.aperture == stop) {
                            camera.setAperture(stop)
                        }
                    }
                }
            }

            section("Profili · tieni premuto per salvare") {
                ForEach(Array(profiles.enumerated()), id: \.offset) { index, profile in
                    profileChip(index, profile)
                }
            }

            Button {
                Haptics.tap()
                camera.reset()
            } label: {
                Text("Riporta tutto in automatico")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.gold)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.large))
        .overlay(RoundedRectangle(cornerRadius: Radius.large).strokeBorder(Color.hairline))
        .padding(.horizontal, 8)
    }

    // una riga di scelte che scorre se non ci stanno
    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).eyebrow()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { content() }
            }
        }
    }

    private func profileChip(_ index: Int, _ profile: Profile) -> some View {
        HStack(spacing: 6) {
            Text("C\(index + 1)").foregroundStyle(Color.gold)
            Text(profile.name)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Color.raised, in: Capsule())
        .onTapGesture {
            Haptics.tap()
            camera.apply(profile)
            withAnimation(.lumio) { showTools = false }
        }
        .onLongPressGesture {
            profiles[index] = camera.currentProfile(name: profile.name)
            Profile.save(profiles)
            Haptics.success()
        }
        .accessibilityAddTraits(.isButton)
    }

    func startFusion(_ kind: Fusion.Kind) {
        withAnimation(.lumio) { showTools = false }
        camera.fuse(kind)
    }
}
