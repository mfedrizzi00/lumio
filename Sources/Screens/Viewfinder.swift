import SwiftUI
import AVFoundation

extension CameraScreen {
    // MARK: mirino

    var preview: some View {
        CameraPreview(session: camera.session,
                      onTap: { camera.focus(at: $0) },
                      onPinch: { camera.pinch($0, began: $1) })
            .aspectRatio(camera.isVideo ? 9.0 / 16.0 : 3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let image = camera.overlay {
                    Image(decorative: image, scale: 1).resizable().allowsHitTesting(false)
                }
            }
            .overlay { if showGrid { ThirdsGrid() } }
            .overlay { LevelLine(level: camera.level) }
            .overlay(alignment: .top) { topMessages }
            .overlay(alignment: .topTrailing) { histogramView }
            .overlay {
                if camera.countdown > 0 {
                    Text("\(camera.countdown)").font(.system(size: 90, weight: .thin))
                }
            }
            .overlay {
                if showCoach && !camera.isVideo {
                    SubjectGuide(level: camera.level, subject: camera.subject)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 26))
            .onChange(of: camera.lastShot) { _, shot in review(shot) }
    }

    func review(_ shot: UIImage?) {
        guard showCoach, let image = shot?.cgImage else { return }
        let orientation = shot?.imageOrientation ?? .up
        Task {
            let result = await ShotReview.make(image, orientation: orientation)
            withAnimation { lastReview = result }
            // il voto se ne va da solo, per liberare il mirino
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if lastReview == result { withAnimation { lastReview = nil } }
        }
    }

    func reviewCard(_ item: ShotReview) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Voto \(item.score)/10").font(.headline).foregroundStyle(Color.gold)
                Spacer()
                Button { withAnimation { lastReview = nil } } label: { Image(systemName: "xmark") }
            }
            if !item.good.isEmpty { Label(item.good, systemImage: "hand.thumbsup") }
            if !item.improve.isEmpty { Label(item.improve, systemImage: "arrow.up.circle") }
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
            if camera.recording {
                Text(String(format: "● %02d:%02d", camera.seconds / 60, camera.seconds % 60))
                    .font(.subheadline.monospacedDigit().bold())
                    .foregroundStyle(.red)
            }
            if !camera.fusionStatus.isEmpty {
                Label(camera.fusionStatus, systemImage: "square.3.layers.3d")
                    .font(.subheadline).padding(12).glass()
            }
            if let item = lastReview { reviewCard(item) }
            if showCoach, !guideOn, lastReview == nil, let advice = camera.advice { adviceCard(advice) }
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
                    Label(advice.title, systemImage: "sun.max").font(.subheadline)
                }
                if let action = advice.action {
                    Button("Applica") { camera.apply(action) }
                        .font(.caption.bold())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.gold, in: Capsule())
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
        if camera.histogramOn {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(camera.histogram.enumerated()), id: \.offset) { _, v in
                    Rectangle().fill(Color.gold).frame(width: 1.5, height: max(1, v * 44))
                }
            }
            .frame(width: 96, height: 44, alignment: .bottomLeading)
            .padding(6)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            .padding(8)
            .allowsHitTesting(false)
        }
    }

    var zoomSteps: [CGFloat] {
        [0.5, 1, 2, camera.teleZoom, camera.teleZoom * 2]
    }

    var lensBar: some View {
        let active = zoomSteps.last { camera.zoom >= $0 - 0.02 } ?? 0.5
        return HStack(spacing: 6) {
            ForEach(zoomSteps, id: \.self) { step in
                Button {
                    camera.setZoom(step)
                } label: {
                    Text(label(step == active ? camera.zoom : step) + (step == active ? "×" : ""))
                        .font(.caption.bold())
                        .foregroundStyle(step == active ? Color.black : Color.white)
                        .frame(width: 46, height: 36)
                        .glassButton(Capsule(), on: step == active)
                }
                .disabled(camera.recording)
            }
        }
    }

    func label(_ z: CGFloat) -> String {
        let rounded = (Double(z) * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
        return text.replacingOccurrences(of: ".", with: ",")
    }
}
