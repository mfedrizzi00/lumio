import SwiftUI
import AVFoundation

extension CameraScreen {
    // MARK: mirino

    var preview: some View {
        CameraPreview(session: camera.session,
                      onTap: { point, place in
                          focusAnchor = place
                          // regolando il fuoco a mano il tocco sposta la lente, non il fuoco
                          camera.focus(at: point, keepFocus: openControl == .focus && camera.values[.focus] != nil)
                          showReticle()
                      },
                      onPinch: { camera.pinch($0, began: $1) },
                      onHold: { point, place in
                          guard !busy else { return }
                          focusAnchor = place
                          Haptics.success()
                          camera.lockFocusExposure(at: point)
                          showReticle()
                      },
                      onDrag: { moved, began in
                          guard camera.mode == .auto, !busy else { return }
                          camera.dragExposure(moved, began: began)
                          if began || !reticleOn { showReticle() }
                      })
            .aspectRatio(camera.isVideo ? 9.0 / 16.0 : 3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let image = camera.overlay {
                    Image(decorative: image, scale: 1).resizable().allowsHitTesting(false)
                }
            }
            // lente di fuoco: ingrandisce il punto toccato mentre regoli il fuoco
            .scaleEffect(magnifying ? 4 : 1, anchor: focusAnchor)
            .animation(.lumio, value: magnifying)
            .overlay { if showGrid && !magnifying { ThirdsGrid(style: GridStyle(rawValue: gridStyle) ?? .thirds) } }
            .overlay { if showLevel { LevelLine(level: camera.level) } }
            .overlay { reticle }
            .overlay(alignment: .top) { topMessages }
            .overlay(alignment: .topTrailing) { histogramView }
            .overlay(alignment: .topLeading) {
                if camera.isVideo { AudioMeter(levels: camera.audioLevels) }
            }
            .overlay {
                if camera.countdown > 0 {
                    Text("\(camera.countdown)").font(.system(size: 96, weight: .ultraLight))
                        .contentTransition(.numericText())
                }
            }
            .overlay {
                if guideOn && !camera.isVideo && !magnifying && !camera.directorOn {
                    SubjectGuide(level: camera.level, subject: camera.subject)
                }
            }
            .overlay {
                if guideOn && camera.directorOn && !camera.isVideo && !magnifying {
                    LumioDirectOverlay(director: camera.director,
                                       shootAnyway: { camera.shootAnyway() })
                }
            }
            .overlay { if camera.denied { CameraDenied() } }
            .clipShape(RoundedRectangle(cornerRadius: Radius.medium))
            .animation(.lumio, value: camera.isVideo)
            .onChange(of: camera.lastShot) { _, shot in review(shot) }
    }

    var magnifying: Bool { magnify && openControl == .focus }

    @ViewBuilder var reticle: some View {
        if (reticleOn || camera.locked) && !magnifying && !camera.directActive && !camera.denied {
            GeometryReader { geo in
                FocusReticle(state: camera.focusState, ev: camera.chosenEV, showsEV: camera.mode == .auto)
                    .position(x: focusAnchor.x * geo.size.width, y: focusAnchor.y * geo.size.height)
            }
            .allowsHitTesting(false)
        }
    }

    // resta tre secondi dall'ultimo tocco; con il blocco resta finché dura
    func showReticle() {
        reticleRun += 1
        let run = reticleRun
        reticleOn = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if run == reticleRun { reticleOn = false }
        }
    }

    // voto e pareri del Coach: solo entrando da AI Coach
    func review(_ shot: UIImage?) {
        guard startGuided, guideOn, let shot, let image = shot.cgImage else { return }
        let orientation = shot.imageOrientation
        let data = camera.lastData
        let detailed = guideOn
        Task {
            guard var result = await ShotReview.make(image, orientation: orientation) else { return }
            if detailed, let checked = await Task.detached(operation: { ShotReview.inspect(shot, data: data) }).value {
                result.measured = true
                result.issues = checked.issues
                result.doubts = checked.doubts
            }
            withAnimation { lastReview = result }
            // il voto se ne va da solo, per liberare il mirino
            try? await Task.sleep(nanoseconds: detailed ? 20_000_000_000 : 8_000_000_000)
            if lastReview == result { withAnimation { lastReview = nil } }
        }
    }

    // tre cose diverse, tenute separate: punteggio estetico, commento dell'IA, misure
    func reviewCard(_ item: ShotReview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Dopo lo scatto").eyebrow(.gold)
                Spacer()
                Button { withAnimation { lastReview = nil } } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Chiudi")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.score.map { "Estetica automatica: \($0)/10" } ?? "Estetica automatica non disponibile")
                            .font(.subheadline)
                        Text("Stima di Apple sul gradimento: non misura errori tecnici")
                            .font(.caption2).foregroundStyle(Color.muted)
                    }
                    if item.measured {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Problemi misurati").eyebrow()
                            if item.issues.isEmpty { Text("Nessuno rilevato dalle misure") }
                            ForEach(item.issues, id: \.self) { Label($0, systemImage: "scope") }
                            ForEach(item.doubts, id: \.self) {
                                Label($0 + " (non sono sicuro)", systemImage: "questionmark.circle")
                                    .foregroundStyle(Color.muted)
                            }
                        }
                    }
                    if !item.good.isEmpty || !item.improve.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Parere dell'IA (può sbagliare)").eyebrow()
                            if !item.good.isEmpty { Label(item.good, systemImage: "hand.thumbsup") }
                            if !item.improve.isEmpty { Label(item.improve, systemImage: "arrow.up.circle") }
                        }
                    } else if item.measured && !item.aiNote.isEmpty {
                        Text(item.aiNote).font(.caption2).foregroundStyle(Color.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: item.measured ? 210 : 130)
            .scrollBounceBehavior(.basedOnSize)
        }
        .font(.caption)
        .padding(12)
        .glass(cornerRadius: 18)
    }

    var topMessages: some View {
        VStack(spacing: 6) {
            if !camera.warning.isEmpty {
                Label(camera.warning, systemImage: "exclamationmark.triangle")
                    .font(.subheadline).padding(12).glass()
            }
            PendingNotice()
            if camera.recording {
                Text((camera.paused ? "❚❚ " : "● ") + Recording.clock(camera.seconds)
                     + (camera.video.codec.isProRes ? " · ProRes" : ""))
                    .font(.subheadline.monospacedDigit().bold())
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.amber, in: Capsule())
                    .foregroundStyle(Color.ink)
            }
            if !camera.fusionStatus.isEmpty {
                Label(camera.fusionStatus, systemImage: "square.3.layers.3d")
                    .font(.subheadline).padding(12).glass()
            }
            if let item = lastReview { reviewCard(item) }
            if !camera.message.isEmpty {
                Text(camera.message).font(.subheadline).padding(10).glass()
            }
        }
        .padding(10)
    }

    func adviceCard(_ advice: Advice) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    showWhy.toggle()
                } label: {
                    Label(advice.title, systemImage: "lightbulb").font(.subheadline)
                }
                if let action = advice.action {
                    GoldButton(title: "Applica") { camera.apply(action) }
                }
            }
            if showWhy {
                Text(advice.why).font(.caption).multilineTextAlignment(.center)
            }
        }
        .padding(12)
        .glass(cornerRadius: 18)
    }

    @ViewBuilder var histogramView: some View {
        if camera.histogramOn, let data = camera.histogram {
            VStack(alignment: .trailing, spacing: 3) {
                Canvas { context, size in
                    let channels: [([Int], Color)] = [(data.red, .red), (data.green, .green), (data.blue, .blue)]
                    for (bins, colour) in channels {
                        let heights = data.normalized(bins)
                        var shape = Path()
                        shape.move(to: CGPoint(x: 0, y: size.height))
                        for (index, height) in heights.enumerated() {
                            let x = size.width * CGFloat(index) / CGFloat(max(1, heights.count - 1))
                            shape.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(height))))
                        }
                        shape.addLine(to: CGPoint(x: size.width, y: size.height))
                        shape.closeSubpath()
                        context.fill(shape, with: .color(colour.opacity(0.35)))
                        context.stroke(shape, with: .color(colour.opacity(0.9)), lineWidth: 0.8)
                    }
                }
                .frame(width: 112, height: 48)
                HStack(spacing: 8) {
                    Text("Ombre \(percent(data.underShare))")
                        .foregroundStyle(data.underShare > 0.02 ? Color.amber : Color.muted)
                    Text("Luci \(percent(data.overShare))")
                        .foregroundStyle(data.overShare > 0.02 ? Color.amber : Color.muted)
                }
                .font(.system(size: 9).monospacedDigit())
            }
            .padding(6)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            .padding(8)
            .allowsHitTesting(false)
        }
    }

    func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    var viewfinderControls: some View {
        VStack(spacing: 8) {
            if let control = openControl {
                dialPanel(control)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                if startGuided && guideOn && showCoachPanel {
                    CoachPanel(camera: camera, guide: guide, exercise: exercise,
                               openLessons: { showLessons = true },
                               endExercise: { exercise = nil })
                }
                if guideOn && !camera.isVideo {
                    LumioDirectControls(director: camera.director, directOn: camera.directorOn,
                                        panelOn: showCoachPanel,
                                        toggleDirect: { if startGuided { camera.directorOn.toggle() } else { guideOn = false } },
                                        scan: { camera.restartDirect() },
                                        cancel: { camera.cancelDirect() },
                                        togglePanel: { withAnimation(.lumio) { showCoachPanel.toggle() } },
                                        showsCoach: startGuided)
                }
                HStack(spacing: 8) {
                    lensBar
                    // la macro può aprirsi da sola: si vede, e si chiude con un tocco
                    if camera.macroOn { Chip(title: "Macro ✕", on: true) { camera.setMacro(false) } }
                }
            }
        }
        .padding(10)
    }

    var lensBar: some View {
        let steps = camera.zoomSteps
        let active = steps.last { camera.zoom >= $0 - 0.02 } ?? steps.first ?? 1
        return HStack(spacing: 2) {
            ForEach(steps, id: \.self) { step in
                Button {
                    Haptics.tick()
                    camera.setZoom(step)
                } label: {
                    let on = step == active
                    Text(label(on ? camera.zoom : step) + (on ? "×" : ""))
                        .font(.system(size: on ? 13 : 12, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.gold : Color.white)
                        .frame(width: on ? 44 : 34, height: on ? 44 : 34)
                        .background(on ? Color.black.opacity(0.55) : Color.clear, in: Circle())
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .disabled(camera.recording)
            }
        }
        .padding(4)
        .background(.black.opacity(0.35), in: Capsule())
        .animation(.lumio, value: active)
    }

    func label(_ z: CGFloat) -> String {
        let rounded = (Double(z) * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
        return text.replacingOccurrences(of: ".", with: ",")
    }
}

// Livelli del microfono, una barra per canale
struct AudioMeter: View {
    let levels: [Double]

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            Image(systemName: levels.isEmpty ? "mic.slash" : "mic")
                .font(.system(size: 10))
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule().fill(Color.white.opacity(0.2))
                    .frame(width: 4, height: 44)
                    .overlay(alignment: .bottom) {
                        Capsule().fill(level > 0.92 ? Color.amber : Color.gold)
                            .frame(height: 44 * level)
                    }
            }
        }
        .padding(6)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        .padding(8)
        .allowsHitTesting(false)
    }
}
