import SwiftUI
import UIKit
import Photos

struct ResultView: View {
    let image: UIImage
    var onNewShot: () -> Void

    @State private var saveMessage: String?
    @State private var showShare = false

    var body: some View {
        VStack {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .background(Color.black)

            if let saveMessage {
                Text(saveMessage).foregroundStyle(.secondary).font(.footnote)
            }

            HStack(spacing: 12) {
                Button { showShare = true } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity).padding()
                }
                .buttonStyle(.bordered)

                Button { save() } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity).padding()
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal)

            Button {
                onNewShot()
            } label: {
                Text("New Shot").frame(maxWidth: .infinity).padding()
            }
            .buttonStyle(.borderedProminent)
            .padding()
        }
        .navigationTitle("Result")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { onNewShot() }
            }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [image])
        }
    }

    private func save() {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in saveMessage = "Photos access denied" }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAsset(from: image)
            } completionHandler: { ok, err in
                Task { @MainActor in
                    saveMessage = ok ? "Saved to Photos" : "Save failed: \(err?.localizedDescription ?? "?")"
                }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
