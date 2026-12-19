import AppKit
import CoreImage

/// The strip of desktop wallpaper that sits behind the bar.
///
/// The bar window covers the macOS menu bar. Painting the exact slice of
/// wallpaper the menu bar would have shown makes the bar look transparent
/// while hiding the system menu bar underneath, with no system setting changed.
final class Backdrop: ObservableObject {
    @Published private(set) var sharp: CGImage?
    @Published private(set) var blurred: CGImage?
    /// True in a native fullscreen space: what sits behind the bar there is the
    /// black strip macOS leaves beside the notch, not the wallpaper.
    @Published var blackout = false

    private var signature = ""
    private static let ci = CIContext()

    func update(screen: NSScreen, barHeight: CGFloat, sync: Bool = false) {
        let url = NSWorkspace.shared.desktopImageURL(for: screen)
        let opts = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        let mtime = url.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        let sig = "\(url?.path ?? "-")|\(mtime?.timeIntervalSince1970 ?? 0)|\(screen.frame)|\(barHeight)|\(screen.backingScaleFactor)"
        guard sig != signature else { return }
        signature = sig

        let size = screen.frame.size
        let scale = screen.backingScaleFactor
        let scaling = (opts[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) }
            ?? .scaleProportionallyUpOrDown
        let clip = (opts[.allowClipping] as? NSNumber)?.boolValue ?? true
        let fill = (opts[.fillColor] as? NSColor)?.usingColorSpace(.sRGB)?.cgColor

        let work = {
            let result = url.flatMap {
                Self.render(url: $0, screen: size, scale: scale, barHeight: barHeight,
                            scaling: scaling, clip: clip, fill: fill)
            }
            let apply = { self.sharp = result?.sharp; self.blurred = result?.blurred }
            if sync { apply() } else { DispatchQueue.main.async(execute: apply) }
        }
        if sync { work() } else { DispatchQueue.global(qos: .userInitiated).async(execute: work) }
    }

    /// Uses the top strip of a picture already at the size of the screen, for the README images.
    func loadDemo(wallpaper: CGImage, barHeight: CGFloat, scale: CGFloat) {
        let width = CGFloat(wallpaper.width), barPx = (barHeight * scale).rounded()
        sharp = wallpaper.cropping(to: CGRect(x: 0, y: 0, width: width, height: barPx))
        let soft = CIImage(cgImage: wallpaper)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 14 * scale)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35])
        blurred = Self.ci.createCGImage(soft, from: CGRect(x: 0, y: CGFloat(wallpaper.height) - barPx, width: width, height: barPx))
    }

    private static func render(url: URL, screen: CGSize, scale: CGFloat, barHeight: CGFloat,
                               scaling: NSImageScaling, clip: Bool, fill: CGColor?) -> (sharp: CGImage, blurred: CGImage)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let iw = CGFloat(image.width), ih = CGFloat(image.height)

        // Where macOS draws the picture on the full screen, in points.
        var dest: CGRect
        switch scaling {
        case .scaleAxesIndependently:
            dest = CGRect(origin: .zero, size: screen)
        case .scaleNone:
            let w = iw / scale, h = ih / scale
            dest = CGRect(x: (screen.width - w) / 2, y: (screen.height - h) / 2, width: w, height: h)
        default:
            let fx = screen.width / iw, fy = screen.height / ih
            let f = clip ? max(fx, fy) : min(fx, fy)
            dest = CGRect(x: (screen.width - iw * f) / 2, y: (screen.height - ih * f) / 2,
                          width: iw * f, height: ih * f)
        }

        // Render a strip taller than the bar so the blur has real pixels to pull from.
        let pad: CGFloat = 80
        let stripH = barHeight + pad
        let pw = Int((screen.width * scale).rounded()), ph = Int((stripH * scale).rounded())
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(fill ?? CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high
        // The context shows the top `stripH` points of the screen.
        dest.origin.y -= screen.height - stripH
        ctx.draw(image, in: dest)
        guard let tall = ctx.makeImage() else { return nil }

        let barPx = (barHeight * scale).rounded()
        guard let sharp = tall.cropping(to: CGRect(x: 0, y: 0, width: CGFloat(pw), height: barPx)) else { return nil }

        let top = CGRect(x: 0, y: CGFloat(ph) - barPx, width: CGFloat(pw), height: barPx)
        let soft = CIImage(cgImage: tall)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 14 * scale)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35])
        guard let blurred = ci.createCGImage(soft, from: top) else { return nil }
        return (sharp, blurred)
    }
}
