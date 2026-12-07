import AppKit
import SwiftUI

enum PlanetTheme {
    static let canvas = Color(red: 0.064, green: 0.061, blue: 0.102)
    static let sidebar = Color(red: 0.087, green: 0.081, blue: 0.134)
    static let card = Color(red: 0.125, green: 0.111, blue: 0.180)
    static let ink = Color(red: 0.958, green: 0.935, blue: 0.987)
    static let muted = Color(red: 0.731, green: 0.699, blue: 0.804)
    static let accent = Color(red: 0.825, green: 0.750, blue: 1)
    static let edge = Color(red: 0.723, green: 0.668, blue: 0.898).opacity(0.24)

    static let icon = loadImage("VoiceTuT", extension: "icns")
    static let illustration = loadImage("VoiceTuT-Planet", extension: "jpg")

    private static func loadImage(_ name: String, extension fileExtension: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: fileExtension) else { return nil }
        return NSImage(contentsOf: url)
    }
}

extension View {
    func planetCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: [PlanetTheme.card, PlanetTheme.sidebar],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(PlanetTheme.edge, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}
