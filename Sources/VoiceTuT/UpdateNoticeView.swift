import AppKit
import SwiftUI

struct UpdateNoticeView: View {
    let notice: AppUpdates.Notice
    let dismiss: () -> Void

    private var release: MacRelease? {
        if case .available(let release) = notice { return release }
        return nil
    }

    private var title: String {
        switch notice {
        case .available: return "Доступна новая версия"
        case .current: return "У тебя актуальная версия"
        case .failed: return "Не удалось проверить обновления"
        }
    }

    private var detail: String {
        switch notice {
        case .available(let release):
            return "VoiceTuT \(release.version) · у тебя установлена \(BuildInfo.version)"
        case .current:
            return "Установлена версия VoiceTuT \(BuildInfo.version)."
        case .failed:
            return "Попробуй проверить обновления чуть позже."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(nsImage: PlanetTheme.icon ?? NSApp.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 66, height: 66)
                .shadow(color: .black.opacity(0.40), radius: 8, y: 5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 28, weight: .semibold))
                    .tracking(-0.8)
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(PlanetTheme.muted)
            }
            Divider().overlay(PlanetTheme.edge).padding(.top, 6)
            HStack(spacing: 10) {
                Spacer()
                if let release {
                    Button("Позже", action: dismiss)
                        .buttonStyle(UpdateActionStyle(primary: false))
                        .keyboardShortcut(.cancelAction)
                    Button {
                        if NSWorkspace.shared.open(release.page) { dismiss() }
                    } label: {
                        HStack(spacing: 8) {
                            Text("Открыть выпуск")
                            Rectangle().fill(.black.opacity(0.19)).frame(width: 1, height: 13)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                        }
                    }
                    .accessibilityLabel("Открыть выпуск на GitHub")
                    .buttonStyle(UpdateActionStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Закрыть", action: dismiss)
                        .buttonStyle(UpdateActionStyle(primary: true))
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .foregroundStyle(PlanetTheme.ink)
        .padding(26)
        .frame(width: 436)
        .background {
            LinearGradient(colors: [Color(red: 0.16, green: 0.13, blue: 0.22), PlanetTheme.canvas],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: .topTrailing) {
                    if release != nil, let illustration = PlanetTheme.illustration {
                        Image(nsImage: illustration)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 380, height: 218, alignment: .topTrailing)
                            .clipped()
                            .opacity(0.70)
                            .mask {
                                RadialGradient(colors: [.black, .black.opacity(0.78), .clear],
                                               center: UnitPoint(x: 0.82, y: 0.23),
                                               startRadius: 24, endRadius: 174)
                            }
                    }
                }
        }
        .clipShape(.rect(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(Color(red: 0.52, green: 0.45, blue: 0.58), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.72), radius: 26, y: 15)
    }
}

private struct UpdateActionStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(primary ? Color(red: 0.15, green: 0.10, blue: 0.23) : PlanetTheme.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background {
                RoundedRectangle(cornerRadius: 8).fill(
                    LinearGradient(colors: primary
                                   ? [Color(red: 0.92, green: 0.86, blue: 1), PlanetTheme.accent]
                                   : [.white.opacity(0.07), .white.opacity(0.035)],
                                   startPoint: .top, endPoint: .bottom)
                )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(.white.opacity(primary ? 0.48 : 0.15), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}
