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
            .overlay { if camera.denied { CameraDenied() } }
            .clipShape(RoundedRectangle(cornerRadius: Radius.medium))
            .animation(.lumio, value: camera.isVideo)
    }

    var magnifying: Bool { magnify && openControl == .focus }

    @ViewBuilder var reticle: some View {
        if (reticleOn || camera.locked) && !magnifying && !camera.denied {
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
            if !camera.message.isEmpty {
                Text(camera.message).font(.subheadline).padding(10).glass()
            }
        }
        .padding(10)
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
                DialPanel(camera: camera, control: control)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                HStack(spacing: 8) {
                    LensBar(camera: camera)
                    // la macro può aprirsi da sola: si vede, e si chiude con un tocco
                    if camera.macroOn { Chip(title: "Macro ✕", on: true) { camera.setMacro(false) } }
                }
            }
        }
        .padding(10)
    }
}

// Obiettivi veri dell'iPhone, con lo zoom di adesso
struct LensBar: View {
    @ObservedObject var camera: CameraModel

    var body: some View {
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

    private func label(_ z: CGFloat) -> String {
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
