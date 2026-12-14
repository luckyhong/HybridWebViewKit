import UIKit

/// Settings-style icons: a white symbol on a rounded, colored square.
@MainActor
enum DemoIcon {
    private static var cache: [String: UIImage] = [:]

    static func image(symbolName: String, tint: DemoTint, size: CGFloat = 30) -> UIImage {
        let key = "\(symbolName)-\(tint)-\(size)"
        if let image = cache[key] { return image }
        let configuration = UIImage.SymbolConfiguration(pointSize: size * 0.5, weight: .semibold)
        let symbol = (UIImage(systemName: symbolName, withConfiguration: configuration)
            ?? UIImage(systemName: "square.dashed", withConfiguration: configuration))?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let image = UIGraphicsImageRenderer(size: bounds.size).image { _ in
            tint.color.setFill()
            UIBezierPath(roundedRect: bounds, cornerRadius: size * 0.225).fill()
            if let symbol {
                let fitted = symbol.size
                let origin = CGPoint(x: (size - fitted.width) / 2, y: (size - fitted.height) / 2)
                symbol.draw(in: CGRect(origin: origin, size: fitted))
            }
        }
        let result = image.withRenderingMode(.alwaysOriginal)
        cache[key] = result
        return result
    }

    static func image(for demo: Demo, size: CGFloat = 30) -> UIImage {
        image(symbolName: demo.symbolName, tint: demo.tint, size: size)
    }
}
