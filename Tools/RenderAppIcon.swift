import AppKit
import SwiftUI

/// Reuses the actual SwiftUI character so the launcher and app stay consistent.
/// Run with AssistantProtocol.swift, GrokiSettings.swift and GrokiCharacter.swift as source inputs.
@main
struct RenderAppIcon {
    @MainActor
    static func main() throws {
        let artwork = ZStack {
            Color(red: 0.012, green: 0.035, blue: 0.065)
            GrokiCharacter(state: .idle, allowsAnimation: false)
                .frame(width: 1000, height: 1000)
        }
        .frame(width: 1024, height: 1024)
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = 1
        renderer.isOpaque = true
        guard let source = renderer.cgImage,
              let context = CGContext(data: nil, width: 1024, height: 1024,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.draw(source, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
        guard let opaque = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: opaque).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for path in CommandLine.arguments.dropFirst() {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
