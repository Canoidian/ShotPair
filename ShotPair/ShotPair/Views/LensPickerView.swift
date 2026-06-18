import SwiftUI

struct LensPickerView: View {
    @ObservedObject var camera: CameraController

    var body: some View {
        HStack(spacing: 8) {
            ForEach(camera.availableLenses) { option in
                Button {
                    HapticManager.shared.light()
                    camera.switchLens(option.lens)
                } label: {
                    Text(option.label)
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                        .frame(minWidth: 34, minHeight: 34)
                        .foregroundStyle(camera.currentLens == option.lens ? Theme.bg : Theme.text)
                        .background(camera.currentLens == option.lens ? Theme.accent : Color.black.opacity(0.35),
                                    in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
    }
}
