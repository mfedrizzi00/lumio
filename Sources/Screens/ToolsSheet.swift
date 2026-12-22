import SwiftUI

// Strumenti che non servono a ogni scatto
extension CameraScreen {
    var toolsSheet: some View {
        ViewThatFits(in: .vertical) {
            toolsContent
            ScrollView(showsIndicators: false) { toolsContent }
        }
        .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.large))
        .overlay(RoundedRectangle(cornerRadius: Radius.large).strokeBorder(Color.hairline))
        .padding(.horizontal, 8)
    }

    private var toolsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule().fill(Color.hairline).frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)

            section("Aiuti nel mirino") {
                Chip(title: "Griglia", on: showGrid) { showGrid.toggle() }
                Chip(title: camera.zebra.title, on: camera.zebra != .off) {
                    camera.zebra = camera.zebra.next
                    camera.updateOverlays()
                }
                Chip(title: camera.peaking.title, on: camera.peaking != .off) {
                    camera.peaking = camera.peaking.next
                    camera.updateOverlays()
                }
                Chip(title: "Istogramma RGB", on: camera.histogramOn) {
                    camera.histogramOn.toggle()
                    camera.updateOverlays()
                }
            }

            if camera.isVideo {
                section("Fotogrammi al secondo") {
                    ForEach(camera.rates, id: \.self) { rate in
                        Chip(title: "\(rate) fps", on: camera.fps == rate) {
                            camera.fps = rate
                            camera.updateVideo()
                        }
                    }
                }
                if camera.video.colors.count > 1 {
                    section("Colore") {
                        ForEach(camera.video.colors, id: \.self) { color in
                            Chip(title: color.rawValue, on: camera.video.color == color) {
                                camera.setVideo(color: color)
                            }
                        }
                    }
                }
                if camera.video.codecs.count > 1 {
                    section("Codec") {
                        ForEach(camera.video.codecs, id: \.self) { codec in
                            Chip(title: codec.rawValue, on: camera.video.codec == codec) {
                                camera.setVideo(codec: codec)
                            }
                        }
                    }
                }
                if camera.video.stabs.count > 1 {
                    section("Stabilizzazione") {
                        ForEach(camera.video.stabs, id: \.self) { mode in
                            Chip(title: mode.rawValue, on: camera.video.stab == mode) {
                                camera.setVideo(stab: mode)
                            }
                        }
                    }
                }
                if !camera.microphones.isEmpty {
                    section("Microfono") {
                        ForEach(camera.microphones, id: \.key) { source in
                            Chip(title: source.name, on: camera.microphone == source.key) {
                                camera.selectMicrophone(source)
                            }
                        }
                    }
                }
            } else {
                section("Più scatti in uno") {
                    Chip(title: "HDR") { startFusion(.hdr) }
                    if camera.controls.contains(.focus) {
                        Chip(title: "Focus stacking") { startFusion(.focus) }
                    }
                    if camera.controls.contains(.iso) {
                        Chip(title: "Notte su cavalletto") {
                            withAnimation(.lumio) { showTools = false }
                            camera.shootNight()
                        }
                    }
                }
                if camera.maxBracket >= 3 {
                    section("Bracketing AEB") {
                        ForEach([3, 5].filter { $0 <= camera.maxBracket }, id: \.self) { count in
                            Chip(title: "\(count) scatti") {
                                withAnimation(.lumio) { showTools = false }
                                camera.shootBracket(count: count)
                            }
                        }
                        Chip(title: "Passo ±\(Int(camera.bracketStep)) EV") {
                            camera.bracketStep = camera.bracketStep == 1 ? 2 : 1
                        }
                    }
                }
            }

            if camera.macroAvailable {
                section("Da vicino") {
                    Chip(title: "Macro", on: camera.macroOn) { camera.setMacro(!camera.macroOn) }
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

            if !camera.controls.contains(.aperture) && camera.apertures.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Apertura").eyebrow()
                    Text(camera.apertureNote).font(.caption).foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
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
            if let value = profile.grid { showGrid = value }
            if let value = profile.coach { showCoach = value }
            withAnimation(.lumio) { showTools = false }
        }
        .onLongPressGesture {
            var saved = camera.currentProfile(name: profile.name)
            saved.grid = showGrid
            saved.coach = showCoach
            profiles[index] = saved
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
