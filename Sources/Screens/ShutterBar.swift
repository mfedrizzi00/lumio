import SwiftUI

extension CameraScreen {
    var shutterBar: some View {
        VStack(spacing: 4) {
            HStack {
                if camera.recording { pauseButton } else { thumbnail }
                Spacer()
                shutter
                Spacer()
                // a destra resta lo spazio, per tenere lo scatto al centro
                Color.clear.frame(width: 50, height: 50)
            }
            .padding(.horizontal, 36)
            modeSwitch
        }
        .padding(.top, 4)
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
        ShotThumbnail(shot: camera.lastShot, latest: latest) { go(.gallery) } onOpen: {
            showEditor = true
            camera.pause()
        }
        .disabled(busy)
    }

    private var shutter: some View { ShutterButton(recording: camera.recording, isVideo: camera.isVideo) { camera.capture() } }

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
            withAnimation(.lumio) {
                openControl = nil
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

// L'ultimo scatto: si apre nello Studio. Senza scatti nuovi si apre la Libreria
struct ShotThumbnail: View {
    let shot: UIImage?
    let latest: UIImage?
    let onGallery: () -> Void
    let onOpen: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            if shot == nil { onGallery() } else { onOpen() }
        } label: {
            Color.graphite
                .overlay {
                    if let image = shot ?? latest {
                        Image(uiImage: image).resizable().scaledToFill()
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
        .contextMenu { Button("Apri la Libreria", systemImage: "square.grid.2x2") { onGallery() } }
        .accessibilityLabel(shot == nil ? "Libreria" : "Modifica ultima foto")
    }
}

struct ShutterButton: View {
    var recording = false
    var isVideo = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack {
                Circle().strokeBorder(Color.gold, lineWidth: 1.5).frame(width: 76, height: 76)
                RoundedRectangle(cornerRadius: recording ? 8 : 32)
                    .fill(isVideo ? Color.amber : Color.white)
                    .frame(width: recording ? 32 : 64, height: recording ? 32 : 64)
            }
            .animation(.lumio, value: recording)
            .animation(.lumio, value: isVideo)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(isVideo ? (recording ? "Ferma video" : "Registra") : "Scatta")
    }
}
