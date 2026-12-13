import SwiftUI

enum OverlayState: Equatable {
    case recording
    case transcribing
    case message(String, isError: Bool)
}

@MainActor
final class LiveTextModel: ObservableObject {
    @Published var text = ""
    @Published var isTruncated = false

    func reset() {
        text = ""
        isTruncated = false
    }
}

struct DictationOverlayView: View {
    @ObservedObject var recorder: AudioRecorder
    @ObservedObject var liveText: LiveTextModel
    @ObservedObject private var loc = LocalizationManager.shared
    var state: OverlayState

    private var showsLiveText: Bool {
        !liveText.text.isEmpty && (state == .recording || state == .transcribing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            statusRow
            if showsLiveText {
                Text((liveText.isTruncated ? "… " : "") + liveText.text)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 480, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: showsLiveText ? 16 : 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: showsLiveText ? 16 : 22, style: .continuous)
                        .stroke(Color.white.opacity(0.15), lineWidth: 1)
                )
        }
        .shadow(color: Color.black.opacity(0.25), radius: 10, x: 0, y: 4)
        .animation(.easeOut(duration: 0.15), value: liveText.text)
        // The panel is larger than the HUD; keep the HUD at its top centre.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 4)
    }

    @ViewBuilder
    private var statusRow: some View {
        HStack(spacing: 12) {
            if state == .recording {
                ZStack {
                    Circle()
                        .fill(Color.red.opacity(0.2))
                        .frame(width: 24, height: 24)
                    Circle()
                        .fill(Color.red)
                        .frame(width: 10, height: 10)
                }

                HStack(spacing: 3) {
                    ForEach(0..<4, id: \.self) { index in
                        let factor = Float(index + 1) / 4.0
                        let height = CGFloat(max(4, min(18, Double(recorder.audioLevel) * 20.0 * Double(factor))))
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.red)
                            .frame(width: 3, height: height)
                            .animation(.easeOut(duration: 0.08), value: recorder.audioLevel)
                    }
                }
                .frame(width: 20, height: 18)

                Text(loc.string("menu_recording"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            } else if case let .message(text, isError) = state {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .foregroundStyle(isError ? Color.orange : Color.secondary)
                Text(text)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView()
                    .controlSize(.small)

                Text(loc.string("menu_transcribing"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            }
        }
    }
}
