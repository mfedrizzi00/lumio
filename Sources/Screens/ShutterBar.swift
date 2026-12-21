import SwiftUI

extension CameraScreen {
    var shutterBar: some View {
        VStack(spacing: 4) {
            HStack {
                if camera.recording { pauseButton } else { thumbnail }
                Spacer()
                shutter
                Spacer()
                coachButton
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
        Button {
            Haptics.tap()
            showEditor = true
            guide.stop()
            camera.pause()
        } label: {
            Color.graphite
                .overlay {
                    if let shot = camera.lastShot {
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
        .accessibilityLabel("Modifica ultima foto")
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

    private var coachButton: some View {
        Button {
            Haptics.tap()
            toggleGuide()
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(guideOn ? Color.ink : Color.gold)
                .frame(width: 50, height: 50)
                .background(guideOn ? Color.gold : Color.graphite, in: Circle())
                .overlay(Circle().strokeBorder(Color.hairline))
        }
        .buttonStyle(PressStyle())
        .disabled(busy)
        .accessibilityLabel("AI Coach")
    }

    private var modeSwitch: some View {
        HStack(spacing: 28) {
            mode("Foto", video: false)
            mode("Video", video: true)
        }
        .disabled(busy)
        .opacity(busy ? 0.4 : 1)
    }

    private func mode(_ title: String, video: Bool) -> some View {
        let active = camera.isVideo == video
        return Button {
            guard !active else { return }
            Haptics.tick()
            guide.stop()
            withAnimation(.lumio) {
                guideOn = false
                camera.setVideoMode(video)
            }
        } label: {
            VStack(spacing: 4) {
                Text(title).eyebrow(active ? .gold : .muted)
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
