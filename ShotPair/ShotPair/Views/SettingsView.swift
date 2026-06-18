import SwiftUI

struct SettingsView: View {
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 12) {
                    NavigationLink {
                        DisplayNameView(isFirstLaunch: false)
                    } label: {
                        row(icon: "person.crop.circle", title: "Your Name")
                    }
                    NavigationLink {
                        ThemePickerView()
                    } label: {
                        row(icon: "paintpalette", title: "Theme")
                    }
                    NavigationLink {
                        TipJarView()
                    } label: {
                        row(icon: "heart", title: "Tip Jar")
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
    }

    @ViewBuilder
    private func row(icon: String, title: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            Text(title)
                .font(.system(.body, design: .rounded).weight(.medium))
                .foregroundStyle(Theme.text)
            Spacer()
            Image(systemName: "chevron.right")
                .foregroundStyle(Theme.dim)
                .font(.system(.footnote, design: .rounded).weight(.semibold))
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.stroke))
    }
}

#Preview { NavigationStack { SettingsView() } }
