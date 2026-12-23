import SwiftUI

extension CameraScreen {
    var shutterBar: some View {
        VStack(spacing: 4) {
            HStack {
                if camera.recording { pauseButton } else { thumbnail }
                Spacer()
                shutter
                Spacer()
                // a destra DIRECT; dov'è già aperto o non serve resta lo spazio, per tenere lo scatto al centro
                if startGuided || camera.isVideo { Color.clear.frame(width: 50, height: 50) } else { directButton }
            }
            .padding(.horizontal, 36)
            modeSwitch
        }
        .padding(.top, 4)
    }

    private var directButton: some View {
        Button {
            Haptics.tap()
            withAnimation(.lumio) {
                openControl = nil
                if !guideOn { camera.directorOn = true }
                guideOn.toggle()
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "viewfinder").font(.system(size: 20, weight: .light))
                Text("DIRECT").font(.system(size: 8, weight: .semibold)).tracking(0.8)
            }
            .foregroundStyle(guideOn ? Color.gold : Color.white)
            .frame(width: 50, height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(busy)
        .accessibilityLabel(guideOn ? "Chiudi LUMIO DIRECT" : "Apri LUMIO DIRECT")
    }

    private var pauseButton: some View {
        Button {
            Haptics.tap()
            camera.togglePause()
        } label: {
            Image(systemName: camera.paused ? "play.fill" : "pause.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color.gold)
                .frame(width: 50, height: 50)
                .background(Color.graphite, in: Circle())
                .overlay(Circle().strokeBorder(Color.hairline))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(camera.paused ? "Riprendi" : "Pausa")
    }

    private var thumbnail: some View {
        Button {
            Haptics.tap()
            // senza scatti nuovi si apre la Libreria
            guard camera.lastShot != nil else { return go(.gallery) }
            showEditor = true
            guide.stop()
            camera.pause()
        } label: {
            Color.graphite
                .overlay {
                    if let shot = camera.lastShot ?? latest {
                        Image(uiImage: shot).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo").font(.system(size: 18, weight: .light))
                            .foregroundStyle(Color.muted)
                    }
                }
                .frame(width: 50, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Radius.small).strokeBorder(Color.hairline))
        }
        .buttonStyle(PressStyle())
        .disabled(busy)
        .contextMenu { Button("Apri la Libreria", systemImage: "square.grid.2x2") { go(.gallery) } }
        .accessibilityLabel(camera.lastShot == nil ? "Libreria" : "Modifica ultima foto")
    }

    private var shutter: some View {
        Button {
            Haptics.tap()
            camera.capture()
        } label: {
            ZStack {
                Circle().strokeBorder(Color.gold, lineWidth: 1.5).frame(width: 76, height: 76)
                RoundedRectangle(cornerRadius: camera.recording ? 8 : 32)
                    .fill(camera.isVideo ? Color.amber : Color.white)
                    .frame(width: camera.recording ? 32 : 64, height: camera.recording ? 32 : 64)
            }
            .animation(.lumio, value: camera.recording)
            .animation(.lumio, value: camera.isVideo)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(camera.isVideo ? (camera.recording ? "Ferma video" : "Registra") : "Scatta")
    }

    private var modeSwitch: some View {
        HStack(spacing: 20) { ForEach(CaptureMode.allCases, id: \.self) { mode($0) } }
        .disabled(busy)
        .opacity(busy ? 0.4 : 1)
    }

    private func mode(_ target: CaptureMode) -> some View {
        let active = camera.mode == target, video = target == .video
        return Button {
            guard !active else { return }
            Haptics.tick()
            guide.stop()
            withAnimation(.lumio) {
                openControl = nil
                // il coach vale per le foto: tornando da Video si riapre se eri entrato da lì
                if video { guideOn = false } else if camera.isVideo { guideOn = startGuided }
                camera.setVideoMode(video)
                if !video { camera.setPro(target == .pro) }
            }
        } label: {
            VStack(spacing: 4) {
                Text(target.rawValue).eyebrow(active ? .gold : .muted)
                if active {
                    Capsule().fill(Color.gold).frame(width: 16, height: 2)
                        .matchedGeometryEffect(id: "mode", in: modeLine)
                } else {
                    Color.clear.frame(width: 16, height: 2)
                }
            }
            .frame(width: 60, height: 30)
            .contentShape(Rectangle())
        }
    }
}
