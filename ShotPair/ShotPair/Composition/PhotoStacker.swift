import UIKit

enum PhotoStacker {
    static func stack(top: UIImage, bottom: UIImage, axis: StackAxis) -> UIImage {
        switch axis {
        case .vertical:
            let w = min(top.size.width, bottom.size.width)
            let topH = top.size.height * (w / top.size.width)
            let botH = bottom.size.height * (w / bottom.size.width)
            let size = CGSize(width: w, height: topH + botH)
            let r = UIGraphicsImageRenderer(size: size)
            return r.image { _ in
                top.draw(in: CGRect(x: 0, y: 0, width: w, height: topH))
                bottom.draw(in: CGRect(x: 0, y: topH, width: w, height: botH))
            }
        case .horizontal:
            let h = min(top.size.height, bottom.size.height)
            let topW = top.size.width * (h / top.size.height)
            let botW = bottom.size.width * (h / bottom.size.height)
            let size = CGSize(width: topW + botW, height: h)
            let r = UIGraphicsImageRenderer(size: size)
            return r.image { _ in
                top.draw(in: CGRect(x: 0, y: 0, width: topW, height: h))
                bottom.draw(in: CGRect(x: topW, y: 0, width: botW, height: h))
            }
        }
    }
}
