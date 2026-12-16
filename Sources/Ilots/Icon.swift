import SwiftUI

/// The logo: the bar's three islands floating over still water, in the default palette.
/// Drawn on a 1024-point canvas, the size of the largest app icon.
struct IconView: View {
    private let accent = Color(argb: 0xffa8c8ff)
    private let lilac = Color(argb: 0xffdbbce1)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(argb: 0xff2a3246), Color(argb: 0xff0d1017)],
                                     startPoint: .top, endPoint: .bottom))
            // A glow behind the islands, like light on the horizon.
            Circle()
                .fill(RadialGradient(colors: [accent.opacity(0.34), accent.opacity(0.10), .clear],
                                     center: .center, startRadius: 0, endRadius: 400))
                .frame(width: 800, height: 800)
                .scaleEffect(x: 1, y: 0.5)
                .offset(y: -26)

            // Their reflection in the water.
            islands
                .scaleEffect(x: 1, y: -1)
                .opacity(0.13)
                .blur(radius: 7)
                .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                .offset(y: 150)

            islands
                .shadow(color: .black.opacity(0.45), radius: 22, y: 14)
                .offset(y: -26)
        }
        .frame(width: 824, height: 824)
        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.03)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 3))
        .frame(width: 1024, height: 1024)
    }

    /// A round island, the spaces island with its three dots, and a third one.
    private var islands: some View {
        HStack(spacing: 34) {
            Circle()
                .fill(LinearGradient(colors: [accent, Color(argb: 0xff7ea6ee)], startPoint: .top, endPoint: .bottom))
                .frame(width: 156, height: 156)

            HStack(spacing: 26) {
                Circle().fill(accent).frame(width: 50, height: 50)
                Circle().fill(.white.opacity(0.34)).frame(width: 50, height: 50)
                Circle().fill(.white.opacity(0.34)).frame(width: 50, height: 50)
            }
            .frame(width: 300, height: 156)
            .background(Capsule(style: .continuous)
                .fill(LinearGradient(colors: [Color(argb: 0xff3a4258), Color(argb: 0xff272d3d)],
                                     startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 3))

            Capsule(style: .continuous)
                .fill(LinearGradient(colors: [lilac, Color(argb: 0xffb894c4)], startPoint: .top, endPoint: .bottom))
                .frame(width: 196, height: 156)
        }
    }

    /// Writes the logo as a PNG of `size` pixels a side.
    @MainActor
    static func write(to path: String, size: CGFloat = 1024) -> Bool {
        let renderer = ImageRenderer(content: IconView())
        renderer.scale = size / 1024
        guard let cg = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}
