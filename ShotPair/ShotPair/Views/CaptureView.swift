import SwiftUI
import UIKit
import Combine

@MainActor
final class CaptureViewModel: ObservableObject {
    @Published var axis: StackAxis = .vertical
    @Published var composite: UIImage?
    @Published var capturing = false
    @Published var statusText: String = ""

    let camera = CameraController()
    let pair: PairSession
    let isHost: Bool

    private var localPhotos: [UUID: Data] = [:]
    private var remotePhotos: [UUID: Data] = [:]
    private var activeTriggerID: UUID?

    init(pair: PairSession) {
        self.pair = pair
        self.isHost = pair.role == .host
        pair.onMessage = { [weak self] msg in
            self?.handle(msg)
        }
    }

    func bootCamera() async {
        pair.onMessage = { [weak self] msg in self?.handle(msg) }
        await camera.configure()
        camera.start()
    }

    func teardown() {
        camera.stop()
        pair.onMessage = nil
    }

    func setAxis(_ a: StackAxis) {
        axis = a
        if isHost { pair.send(.axisChange(a)) }
    }

    func shoot() {
        guard isHost, !capturing else { return }
        let id = UUID()
        activeTriggerID = id
        capturing = true
        statusText = "Capturing…"
        pair.send(.capture(triggerID: id))
        Task { await localCapture(id: id) }
    }

    private func handle(_ msg: PairMessage) {
        switch msg {
        case .capture(let id):
            guard !isHost else { return }
            activeTriggerID = id
            capturing = true
            statusText = "Capturing…"
            Task { await localCapture(id: id) }
        case .photo(let id, let data):
            remotePhotos[id] = data
            tryCompose(id: id)
        case .axisChange(let a):
            if !isHost { axis = a }
        }
    }

    private func localCapture(id: UUID) async {
        do {
            let data = try await camera.capturePhoto(format: .jpeg)
            localPhotos[id] = data
            pair.send(.photo(triggerID: id, jpeg: data))
            tryCompose(id: id)
        } catch {
            statusText = "capture failed: \(error)"
            capturing = false
        }
    }

    private func tryCompose(id: UUID) {
        guard let local = localPhotos[id], let remote = remotePhotos[id] else { return }
        guard id == activeTriggerID else {
            localPhotos.removeValue(forKey: id)
            remotePhotos.removeValue(forKey: id)
            return
        }
        guard let localImg = UIImage(data: local), let remoteImg = UIImage(data: remote) else {
            statusText = "decode failed"
            capturing = false
            return
        }
        let hostImg = isHost ? localImg : remoteImg
        let guestImg = isHost ? remoteImg : localImg
        composite = PhotoStacker.stack(top: hostImg, bottom: guestImg, axis: axis)
        capturing = false
        statusText = ""
        localPhotos.removeValue(forKey: id)
        remotePhotos.removeValue(forKey: id)
    }

    func clearComposite() {
        composite = nil
        activeTriggerID = nil
        localPhotos.removeAll()
        remotePhotos.removeAll()
    }
}

struct CaptureView: View {
    @StateObject private var vm: CaptureViewModel
    @Environment(\.dismiss) private var dismiss

    init(pair: PairSession) {
        _vm = StateObject(wrappedValue: CaptureViewModel(pair: pair))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreviewView(session: vm.camera.session)
                .ignoresSafeArea()

            VStack {
                HStack {
                    Label("Paired", systemImage: "link")
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    Spacer()
                }
                .padding()

                Spacer()

                if !vm.statusText.isEmpty {
                    Text(vm.statusText)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                }

                if vm.isHost {
                    Picker("Axis", selection: Binding(
                        get: { vm.axis },
                        set: { vm.setAxis($0) }
                    )) {
                        ForEach(StackAxis.allCases) { a in
                            Text(a.label).tag(a)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 40)
                    .padding(.bottom, 8)
                }

                Button(action: { vm.shoot() }) {
                    Circle()
                        .strokeBorder(.white, lineWidth: 4)
                        .frame(width: 78, height: 78)
                        .overlay(Circle().fill(.white).padding(6))
                        .opacity(vm.isHost ? 1 : 0.35)
                }
                .disabled(!vm.isHost || vm.capturing)
                .padding(.bottom, 40)
            }
            .foregroundStyle(.white)
        }
        .task {
            await vm.bootCamera()
        }
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("End") {
                    vm.clearComposite()
                    vm.pair.stop()
                    dismiss()
                }
                .foregroundStyle(.white)
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { vm.composite != nil },
            set: { if !$0 { vm.clearComposite() } }
        )) {
            if let img = vm.composite {
                ResultView(image: img) { vm.clearComposite() }
            }
        }
    }
}
