import SwiftUI

struct ThemePickerView: View {
    @AppStorage(Theme.storageKey) private var selectedID: String = Theme.defaultID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(Palette.all) { palette in
                        row(palette)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
    }

    @ViewBuilder
    private func row(_ p: Palette) -> some View {
        Button {
            selectedID = p.id
        } label: {
            HStack(spacing: 14) {
                swatch(p)
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name)
                        .font(.system(.body, design: .rounded).weight(.medium))
                        .foregroundStyle(Theme.text)
                    Text(p.id == selectedID ? "Selected" : " ")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(Theme.dim)
                }
                Spacer()
                if p.id == selectedID {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(p.id == selectedID ? Theme.accent.opacity(0.6) : Theme.stroke)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func swatch(_ p: Palette) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(p.bg)
            HStack(spacing: 4) {
                Circle().fill(p.surface).frame(width: 10, height: 10)
                Circle().fill(p.text).frame(width: 10, height: 10)
                Circle().fill(p.accent).frame(width: 10, height: 10)
            }
        }
        .frame(width: 64, height: 44)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(p.stroke))
    }
}

#Preview {
    NavigationStack { ThemePickerView() }
}
