import XCTest
import UIKit
@testable import ShotPair

final class PhotoStackerTests: XCTestCase {

    func testVerticalSizeScalesToCommonWidth() {
        let top = solidImage(size: CGSize(width: 200, height: 100), color: .red)
        let bottom = solidImage(size: CGSize(width: 100, height: 100), color: .blue)
        let result = PhotoStacker.stack(top: top, bottom: bottom, axis: .vertical)
        XCTAssertEqual(result.size.width, 100, accuracy: 0.5)
        XCTAssertEqual(result.size.height, 150, accuracy: 0.5)
    }

    func testHorizontalSizeScalesToCommonHeight() {
        let top = solidImage(size: CGSize(width: 100, height: 200), color: .red)
        let bottom = solidImage(size: CGSize(width: 100, height: 100), color: .blue)
        let result = PhotoStacker.stack(top: top, bottom: bottom, axis: .horizontal)
        XCTAssertEqual(result.size.width, 150, accuracy: 0.5)
        XCTAssertEqual(result.size.height, 100, accuracy: 0.5)
    }

    func testHostRendersOnTopVerticalAxis() {
        let top = solidImage(size: CGSize(width: 100, height: 100), color: .red)
        let bottom = solidImage(size: CGSize(width: 100, height: 100), color: .blue)
        let result = PhotoStacker.stack(top: top, bottom: bottom, axis: .vertical)

        let topSample = pixelColor(at: CGPoint(x: 5, y: 5), in: result)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        topSample.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertGreaterThan(r, 0.9)
        XCTAssertLessThan(b, 0.1)

        let bottomSample = pixelColor(at: CGPoint(x: 5, y: 125), in: result)
        bottomSample.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertLessThan(r, 0.1)
        XCTAssertGreaterThan(b, 0.9)
    }

    func testHostRendersOnLeftHorizontalAxis() {
        let top = solidImage(size: CGSize(width: 100, height: 100), color: .red)
        let bottom = solidImage(size: CGSize(width: 100, height: 100), color: .blue)
        let result = PhotoStacker.stack(top: top, bottom: bottom, axis: .horizontal)

        let leftSample = pixelColor(at: CGPoint(x: 5, y: 5), in: result)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        leftSample.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertGreaterThan(r, 0.9)
        XCTAssertLessThan(b, 0.1)

        let rightSample = pixelColor(at: CGPoint(x: 125, y: 5), in: result)
        rightSample.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertLessThan(r, 0.1)
        XCTAssertGreaterThan(b, 0.9)
    }

    private func solidImage(size: CGSize, color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let r = UIGraphicsImageRenderer(size: size, format: format)
        return r.image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func pixelColor(at point: CGPoint, in image: UIImage) -> UIColor {
        guard let cg = image.cgImage else { return .clear }
        let scale = image.scale
        let px = Int(point.x * scale)
        let py = Int(point.y * scale)
        guard let cropped = cg.cropping(to: CGRect(x: px, y: py, width: 1, height: 1)) else { return .clear }
        var rgba: [UInt8] = [0, 0, 0, 0]
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(red: CGFloat(rgba[0])/255, green: CGFloat(rgba[1])/255, blue: CGFloat(rgba[2])/255, alpha: CGFloat(rgba[3])/255)
    }
}
