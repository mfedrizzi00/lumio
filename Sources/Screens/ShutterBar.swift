import SwiftUI
import AVFoundation

extension CameraScreen {
    // MARK: valori e pulsanti

    var valueStrip: some View {
        HStack {
            ForEach(Control.allCases) { control in
                Button {
                    selected = control
                    withAnimation(.spring(duration: 0.3)) { showPanel = true }
                } label: {
                    VStack(spacing: 3) {
                        Text(short(control)).font(.caption2)
                            .foregroundStyle(camera.values[control] != nil ? Color.gold : Color.gray)
                        Text(camera.readout[control] ?? "–").font(.caption.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 10)
        .glass(cornerRadius: 22)
        .padding(.horizontal)
    }

    func short(_ control: Control) -> String {
        switch control {
        case .shutter: return "S"
        case .focus: return "MF"
        default: return control.rawValue
        }
    }

    var shutterBar: some View {
        HStack {
            Button {
                showEditor = true
                guide.stop()
                camera.pause()
            } label: {
                Group {
                    if let shot = camera.lastShot {
                        Image(uiImage: shot).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo")
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .glassButton(RoundedRectangle(cornerRadius: 16))
            }
            .disabled(camera.recording || !camera.fusionStatus.isEmpty)
            Spacer()
            Button { camera.capture() } label: {
                RoundedRectangle(cornerRadius: camera.recording ? 8 : 34)
                    .fill(camera.isVideo ? Color.red : Color.gold)
                    .frame(width: camera.recording ? 34 : 66, height: camera.recording ? 34 : 66)
                    .frame(width: 66, height: 66)
                    .overlay(Circle().stroke(Color.gold, lineWidth: 2).padding(-6))
            }
            Spacer()
            Button { camera.setVideoMode(!camera.isVideo) ; guide.stop(); guideOn = false } label: {
                Image(systemName: camera.isVideo ? "camera" : "video")
                    .font(.title3)
                    .frame(width: 52, height: 52)
                    .glassButton(Circle())
            }
            .disabled(camera.recording)
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 10)
    }
}
