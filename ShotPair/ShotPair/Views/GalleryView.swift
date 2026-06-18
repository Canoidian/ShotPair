import SwiftUI
import Photos
import UIKit
import Combine

@MainActor
final class GalleryViewModel: ObservableObject {
    @Published var assets: [PHAsset] = []
    @Published var images: [String: UIImage] = [:]
    @Published var index: Int = 0
    @Published var working: Bool = false
    @Published var axis: StackAxis = .horizontal

    func load() {
        // Reverse so newest sits at the highest index. With TabView's page style,
        // dragging the finger left-to-right moves to a lower index — which now
        // means "older photo" — matching the user's expected swipe direction.
        assets = Array(ShotPairLibrary.fetchAll().reversed())
        index = max(0, assets.count - 1)
    }

    func image(for asset: PHAsset) async -> UIImage? {
        let cacheKey = "\(asset.localIdentifier)#\(axis.rawValue)"
        if let cached = images[cacheKey] { return cached }
        // Prefer halves: gallery can re-stack on demand at the chosen axis.
        if let halves = ShotPairLibrary.loadHalves(for: asset.localIdentifier) {
            let stacked = PhotoStacker.stack(top: halves.host, bottom: halves.guest, axis: axis)
            images[cacheKey] = stacked
            return stacked
        }
        // Legacy fallback: only the saved composite exists.
        let img = await ShotPairLibrary.loadImage(for: asset)
        if let img { images[cacheKey] = img }
        return img
    }

    func toggleAxis() {
        axis = axis == .horizontal ? .vertical : .horizontal
        HapticManager.shared.light()
    }

    var currentAsset: PHAsset? {
        guard assets.indices.contains(index) else { return nil }
        return assets[index]
    }

    func delete() async {
        guard let asset = currentAsset else { return }
        working = true
        _ = await ShotPairLibrary.delete(asset)
        load()
        if index >= assets.count { index = max(0, assets.count - 1) }
        working = false
    }
}

struct GalleryView: View {
    @StateObject private var vm = GalleryViewModel()
    @State private var showShare = false
    @State private var confirmDelete = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            if vm.assets.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.dim)
                    Text("No paired shots yet")
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(Theme.dim)
                }
            } else {
                TabView(selection: $vm.index) {
                    ForEach(Array(vm.assets.enumerated()), id: \.element.localIdentifier) { idx, asset in
                        AssetPage(asset: asset, vm: vm)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea(edges: .horizontal)
            }

            VStack {
                Spacer()
                if !vm.assets.isEmpty {
                    actionBar
                        .padding(.bottom, 24)
                }
            }

            if vm.working {
                Color.black.opacity(0.3).ignoresSafeArea()
                ProgressView().tint(Theme.accent)
            }
        }
        .navigationTitle("Gallery")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    vm.toggleAxis()
                } label: {
                    Image(systemName: vm.axis == .horizontal ? "rectangle.split.2x1" : "rectangle.split.1x2")
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("Toggle layout")
                .disabled(vm.assets.isEmpty)
            }
        }
        .onAppear { vm.load() }
        .sheet(isPresented: $showShare) {
            if let asset = vm.currentAsset,
               let img = vm.images["\(asset.localIdentifier)#\(vm.axis.rawValue)"] {
                ShareSheet(items: [img])
            }
        }
        .alert("Delete this shot?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Task { await vm.delete() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes the composite from Photos.")
        }
    }

    private var actionBar: some View {
        HStack(spacing: 28) {
            actionButton(icon: "square.and.arrow.up", label: "Share") { showShare = true }
            actionButton(icon: "trash", label: "Delete") { confirmDelete = true }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke))
    }

    @ViewBuilder
    private func actionButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                Text(label)
                    .font(.system(.caption2, design: .rounded))
            }
            .foregroundStyle(Theme.text)
        }
    }
}

private struct AssetPage: View {
    let asset: PHAsset
    @ObservedObject var vm: GalleryViewModel
    @State private var img: UIImage?

    var body: some View {
        ZStack {
            if let img {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView().tint(Theme.dim)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            img = await vm.image(for: asset)
        }
        .onChange(of: vm.axis) { _, _ in
            Task { img = await vm.image(for: asset) }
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
