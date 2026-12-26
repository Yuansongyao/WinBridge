import AppKit
import SwiftUI

@main
enum Icon {
    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let art = BridgeMark().frame(width: 424, height: 424)
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 8)
                    .frame(width: 512, height: 512)
                let renderer = ImageRenderer(content: art)
                renderer.scale = CGFloat(size * scale) / 512
                let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
                let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: url.appendingPathComponent(file))
            }
        }
    }
}
