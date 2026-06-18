import UIKit

enum PhotoStacker {
    // ponytail: 4096 cap + scale=1; raise if users complain about quality.
    static let maxEdge: CGFloat = 4096

    // ponytail: detached task. UIGraphicsImageRenderer is thread-safe per-instance.
    static func stackAsync(top: UIImage, bottom: UIImage, axis: StackAxis) async -> UIImage {
        await Task.detached(priority: .userInitiated) {
            stack(top: top, bottom: bottom, axis: axis)
        }.value
    }

    static func stack(top: UIImage, bottom: UIImage, axis: StackAxis) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        fmt.opaque = true

        switch axis {
        case .vertical:
            let w = min(top.size.width, bottom.size.width)
            let topH = top.size.height * (w / top.size.width)
            let botH = bottom.size.height * (w / bottom.size.width)
            let raw = CGSize(width: w, height: topH + botH)
            let scale = min(1, maxEdge / max(raw.width, raw.height))
            let size = CGSize(width: raw.width * scale, height: raw.height * scale)
            let r = UIGraphicsImageRenderer(size: size, format: fmt)
            return r.image { _ in
                top.draw(in: CGRect(x: 0, y: 0, width: size.width, height: topH * scale))
                bottom.draw(in: CGRect(x: 0, y: topH * scale, width: size.width, height: botH * scale))
            }
        case .horizontal:
            let h = min(top.size.height, bottom.size.height)
            let topW = top.size.width * (h / top.size.height)
            let botW = bottom.size.width * (h / bottom.size.height)
            let raw = CGSize(width: topW + botW, height: h)
            let scale = min(1, maxEdge / max(raw.width, raw.height))
            let size = CGSize(width: raw.width * scale, height: raw.height * scale)
            let r = UIGraphicsImageRenderer(size: size, format: fmt)
            return r.image { _ in
                top.draw(in: CGRect(x: 0, y: 0, width: topW * scale, height: size.height))
                bottom.draw(in: CGRect(x: topW * scale, y: 0, width: botW * scale, height: size.height))
            }
        }
    }
}
