import SwiftUI

/// Picture-first pieces for MCP decision banners: tab-like site boxes joined by
/// an arrow carrying the agent's name, so "WhatsApp → bank" reads at a glance.

enum SiteTileStyle {
    /// A signed-in (/remember) site: purple, lock badge.
    case signedIn
    /// Where something could end up: amber, warning badge.
    case destination
    /// The agent itself.
    case agent

    var color: Color {
        switch self {
        case .signedIn: return Palette.tint
        case .destination: return Palette.paused
        case .agent: return Palette.pairBlue
        }
    }

    var badge: String? {
        switch self {
        case .signedIn: return "lock.fill"
        case .destination: return "exclamationmark.triangle.fill"
        case .agent: return nil
        }
    }
}

/// "web.whatsapp.com" → "Whatsapp", "bbc.co.uk" → "Bbc".
func friendlySiteName(_ host: String) -> String {
    let parts = siteHost(host).split(separator: ".").map(String.init)
    guard parts.count >= 2 else { return host.capitalized }
    let secondLevel: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu"]
    var name = parts[parts.count - 2]
    if parts.count >= 3, secondLevel.contains(name) {
        name = parts[parts.count - 3]
    }
    return name.prefix(1).uppercased() + name.dropFirst()
}

struct SiteTile: View {
    let title: String
    let subtitle: String?
    let style: SiteTileStyle
    var symbol: String? = nil

    init(host: String, style: SiteTileStyle) {
        self.title = friendlySiteName(host)
        self.subtitle = siteHost(host)
        self.style = style
    }

    init(agent: String) {
        self.title = agent
        self.subtitle = "AI agent"
        self.style = .agent
        self.symbol = "sparkles"
    }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(style.color.opacity(0.9))
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.black.opacity(0.8))
                } else {
                    Text(String(title.prefix(1)))
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundColor(.black.opacity(0.8))
                }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let badge = style.badge {
                Image(systemName: badge)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(style.color)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(minWidth: 120, maxWidth: 190, alignment: .leading)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 6,
                                   bottomTrailingRadius: 6, topTrailingRadius: 11)
                .fill(Color.white.opacity(0.08))
        )
        .overlay(
            UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 6,
                                   bottomTrailingRadius: 6, topTrailingRadius: 11)
                .stroke(style.color.opacity(0.85), lineWidth: 1.5)
        )
    }
}

/// A short arrow with an optional label riding on it (usually the agent's name).
struct FlowArrow: View {
    var label: String? = nil
    var color: Color = .white.opacity(0.7)

    var body: some View {
        VStack(spacing: 2) {
            if let label {
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Palette.pairBlue)
                    .lineLimit(1)
            }
            HStack(spacing: 0) {
                Rectangle()
                    .fill(color)
                    .frame(width: 34, height: 2)
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 10))
                    .foregroundColor(color)
            }
        }
        .frame(minWidth: 50)
    }
}
