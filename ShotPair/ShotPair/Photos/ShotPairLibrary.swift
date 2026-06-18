import Foundation
import Photos
import UIKit

// Manages the "ShotPair" Photos album. Only the host saves composites; halves are
// not persisted by default — the user can share or delete from the in-app gallery.
enum ShotPairLibrary {
    static let albumName = "ShotPair"

    static func album() async -> PHAssetCollection? {
        if let existing = fetchAlbum() { return existing }
        return await withCheckedContinuation { (cont: CheckedContinuation<PHAssetCollection?, Never>) in
            var placeholder: PHObjectPlaceholder?
            PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
                placeholder = req.placeholderForCreatedAssetCollection
            } completionHandler: { ok, _ in
                guard ok, let id = placeholder?.localIdentifier else {
                    cont.resume(returning: nil)
                    return
                }
                let result = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil)
                cont.resume(returning: result.firstObject)
            }
        }
    }

    private static func fetchAlbum() -> PHAssetCollection? {
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title = %@", albumName)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts).firstObject
    }

    @discardableResult
    static func saveComposite(_ image: UIImage) async -> String? {
        // Try to save into the "ShotPair" album. Album creation needs full access; if any of that
        // fails, fall back to a bare asset save so the user still gets the shot in Camera Roll.
        if let album = await album() {
            let id: String? = await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
                var placeholder: PHObjectPlaceholder?
                PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.creationRequestForAsset(from: image)
                    placeholder = req.placeholderForCreatedAsset
                    if let p = placeholder, let albumReq = PHAssetCollectionChangeRequest(for: album) {
                        albumReq.addAssets([p] as NSArray)
                    }
                } completionHandler: { ok, err in
                    if let err { print("[ShotPair] album save failed: \(err.localizedDescription)") }
                    cont.resume(returning: ok ? placeholder?.localIdentifier : nil)
                }
            }
            if let id { return id }
        }
        // Fallback: bare asset, no album. Works under add-only permission.
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            var placeholder: PHObjectPlaceholder?
            PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.creationRequestForAsset(from: image)
                placeholder = req.placeholderForCreatedAsset
            } completionHandler: { ok, err in
                if let err { print("[ShotPair] bare save failed: \(err.localizedDescription)") }
                cont.resume(returning: ok ? placeholder?.localIdentifier : nil)
            }
        }
    }

    static func fetchAll() -> [PHAsset] {
        guard let album = fetchAlbum() else { return [] }
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(in: album, options: opts)
        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { a, _, _ in assets.append(a) }
        return assets
    }

    static func delete(_ asset: PHAsset) async -> Bool {
        let id = asset.localIdentifier
        let ok: Bool = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets([asset] as NSArray)
            } completionHandler: { ok, _ in cont.resume(returning: ok) }
        }
        if ok { deleteHalves(for: id) }
        return ok
    }

    // Halves persistence — used so the gallery can re-stack a saved shot on demand.
    // PHAsset localIdentifier contains '/'; sanitize it for a directory name.
    private static func halvesDir(for compositeID: String) -> URL {
        let safe = compositeID.replacingOccurrences(of: "/", with: "_")
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("halves", isDirectory: true).appendingPathComponent(safe, isDirectory: true)
    }

    static func saveHalves(host: Data, guest: Data, for compositeID: String) {
        let dir = halvesDir(for: compositeID)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try host.write(to: dir.appendingPathComponent("host.jpg"), options: .atomic)
            try guest.write(to: dir.appendingPathComponent("guest.jpg"), options: .atomic)
        } catch {
            print("[ShotPair] saveHalves failed: \(error.localizedDescription)")
        }
    }

    static func loadHalves(for compositeID: String) -> (host: UIImage, guest: UIImage)? {
        let dir = halvesDir(for: compositeID)
        guard
            let h = try? Data(contentsOf: dir.appendingPathComponent("host.jpg")),
            let g = try? Data(contentsOf: dir.appendingPathComponent("guest.jpg")),
            let host = UIImage(data: h), let guest = UIImage(data: g)
        else { return nil }
        return (host, guest)
    }

    static func deleteHalves(for compositeID: String) {
        try? FileManager.default.removeItem(at: halvesDir(for: compositeID))
    }

    static func loadImage(for asset: PHAsset, targetSize: CGSize = PHImageManagerMaximumSize) async -> UIImage? {
        await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.isNetworkAccessAllowed = true
            opts.isSynchronous = false
            // ponytail: requestImage may fire multiple times (degraded + final, or error+nil).
            // Resume exactly once on the first usable result so the gallery never hangs.
            let resumed = NSMutableArray()
            PHImageManager.default().requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFit, options: opts) { img, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if degraded && img == nil { return }
                objc_sync_enter(resumed)
                let alreadyResumed = resumed.count > 0
                if !alreadyResumed { resumed.add(true) }
                objc_sync_exit(resumed)
                if !alreadyResumed { cont.resume(returning: img) }
            }
        }
    }
}
