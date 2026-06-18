import SwiftUI

struct DisplayNameView: View {
    @AppStorage(PairSession.displayNameKey) private var name: String = ""
    @Environment(\.dismiss) private var dismiss
    let isFirstLaunch: Bool
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 18) {
                Text(isFirstLaunch ? "What should other phones call you?" : "Your Name")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                TextField("Name", text: $name)
                    .focused($focused)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .font(.system(.title2, design: .rounded))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Theme.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.stroke))
                    .padding(.horizontal, 24)
                    .onChange(of: name) { _, new in
                        name = String(new.prefix(24))
                    }

                Text("Used the next time you host or join.")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(Theme.dim)

                Button {
                    name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                } label: {
                    Text("Save")
                        .font(.system(.body, design: .rounded).weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(isSaveDisabled ? Theme.dim : Theme.accent)
                        .background(Theme.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            isSaveDisabled ? Theme.stroke : Theme.accent.opacity(0.5)
                        ))
                }
                .disabled(isSaveDisabled)
                .padding(.horizontal, 24)

                Spacer()
            }
            .padding(.top, 32)
        }
        .navigationTitle(isFirstLaunch ? "" : "Your Name")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }

    private var isSaveDisabled: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
