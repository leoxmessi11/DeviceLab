import SwiftUI
import UIKit
import WebKit

enum Theme {
    static let accent = Color(red: 0.36, green: 0.42, blue: 0.98)
    static let good = Color(red: 0.13, green: 0.70, blue: 0.45)
    static let warn = Color(red: 0.95, green: 0.62, blue: 0.10)
    static let bad = Color(red: 0.92, green: 0.28, blue: 0.30)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let page = Color(uiColor: .systemGroupedBackground)

    static func color(for status: SessionStatus) -> Color {
        switch status {
        case .inactive: return .secondary
        case .starting: return warn
        case .active: return good
        case .testing: return accent
        case .error: return bad
        }
    }

    static func color(for verdict: TestVerdict) -> Color {
        switch verdict { case .passed: return good; case .warning: return warn; case .failed: return bad }
    }
}

struct StatusPill: View {
    var status: SessionStatus
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Theme.color(for: status)).frame(width: 7, height: 7)
            Text(status.rawValue).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.color(for: status).opacity(0.12), in: Capsule())
        .accessibilityLabel("Status \(status.rawValue)")
    }
}

struct VerdictPill: View {
    var verdict: TestVerdict
    var body: some View {
        Text(verdict.rawValue)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(Theme.color(for: verdict))
            .background(Theme.color(for: verdict).opacity(0.13), in: Capsule())
    }
}

struct StatCard: View {
    var title: String
    var value: String
    var symbol: String
    var tint: Color = Theme.accent
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.headline).foregroundStyle(tint)
            Text(value).font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct Card<Content: View>: View {
    var title: String?
    var systemImage: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Label(title, systemImage: systemImage ?? "circle").font(.headline)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Always-visible reminder that a device is emulated and its location simulated.
struct EmulationBadge: View {
    var config: EnvironmentConfig
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
            Text("Emulated device")
            if config.locationEnabled {
                Text("·")
                Image(systemName: "location.slash")
                Text("Simulated: \(config.location.city)")
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

struct DeviceGlyph: View {
    var spec: DeviceSpec
    var body: some View {
        Image(systemName: spec.hasHomeButton ? "iphone.gen1" : "iphone.gen3")
            .font(.title2)
            .foregroundStyle(spec.platform == .iOS ? Theme.accent : Theme.good)
            .frame(width: 34)
    }
}

// MARK: - Web view hosting

/// Shows a WKWebView at its emulated CSS viewport size, scaled to fit.
final class DeviceScreenHost: UIView {
    var viewport: CGSize = .zero
    var webView: WKWebView? {
        didSet {
            if let old = oldValue, old !== webView, old.superview === self {
                WebViewParking.shared.park(old)
            }
            setNeedsLayout()
        }
    }

    /// When this screen leaves the window (the user switched to another tab of the app) the page moves
    /// to the on-screen parking place, so tests and screenshots keep working; it comes back with the screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            if let wv = webView, wv.superview === self { WebViewParking.shared.park(wv) }
        } else {
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, let wv = webView, viewport.width > 0, viewport.height > 0, bounds.width > 0 else { return }
        if wv.superview !== self { wv.removeFromSuperview(); addSubview(wv) }
        let scale = min(bounds.width / viewport.width, bounds.height / viewport.height)
        wv.transform = .identity
        wv.bounds = CGRect(origin: .zero, size: viewport)
        wv.center = CGPoint(x: bounds.midX, y: bounds.midY)
        wv.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
}

struct DeviceScreen: UIViewRepresentable {
    var webView: WKWebView
    var viewport: CGSize

    func makeUIView(context: Context) -> DeviceScreenHost {
        let host = DeviceScreenHost()
        host.clipsToBounds = true
        host.backgroundColor = .white
        return host
    }

    func updateUIView(_ host: DeviceScreenHost, context: Context) {
        host.viewport = viewport
        if host.webView !== webView { host.webView = webView }
        host.setNeedsLayout()
    }

    static func dismantleUIView(_ host: DeviceScreenHost, coordinator: ()) {
        if let wv = host.webView, wv.superview === host { WebViewParking.shared.park(wv) }
    }
}

struct ParkingLotView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        WebViewParking.shared.container = view
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// A phone-shaped frame around the emulated screen.
struct PhoneFrame<Screen: View>: View {
    var config: EnvironmentConfig
    @ViewBuilder var screen: Screen

    var body: some View {
        let vp = config.viewportSize
        let spec = config.spec
        let landscape = config.orientation == .landscape
        let chin: CGFloat = spec.hasHomeButton ? 54 : 12
        GeometryReader { geo in
            let available = CGSize(width: geo.size.width - 24 - (landscape ? chin * 2 : 0),
                                   height: geo.size.height - 24 - (landscape ? 0 : chin * 2))
            let scale = max(0.1, min(available.width / vp.width, available.height / vp.height))
            let screenSize = CGSize(width: vp.width * scale, height: vp.height * scale)
            let radius = CGFloat(spec.cornerRadius) * scale + (spec.hasHomeButton ? 2 : 4)
            ZStack {
                RoundedRectangle(cornerRadius: radius + 10, style: .continuous)
                    .fill(Color(white: 0.08))
                    .frame(width: screenSize.width + (landscape ? chin * 2 : 0) + 16,
                           height: screenSize.height + (landscape ? 0 : chin * 2) + 16)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                screen
                    .frame(width: screenSize.width, height: screenSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                if spec.hasHomeButton {
                    Circle().strokeBorder(Color(white: 0.35), lineWidth: 2)
                        .frame(width: 34, height: 34)
                        .offset(x: landscape ? screenSize.width / 2 + chin / 2 + 4 : 0,
                                y: landscape ? 0 : screenSize.height / 2 + chin / 2 + 4)
                    Capsule().fill(Color(white: 0.25)).frame(width: landscape ? 5 : 44, height: landscape ? 44 : 5)
                        .offset(x: landscape ? -(screenSize.width / 2 + chin / 2 + 4) : 0,
                                y: landscape ? 0 : -(screenSize.height / 2 + chin / 2 + 4))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

extension Date {
    var relative: String { RelativeDateTimeFormatter().localizedString(for: self, relativeTo: Date()) }
}

extension Int {
    var byteText: String { ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .file) }
}
