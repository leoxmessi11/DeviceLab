import Foundation

/// Mobile platform family that a device profile represents.
enum DevicePlatform: String, Codable, CaseIterable, Identifiable {
    case iOS = "iOS"
    case android = "Android"
    var id: String { rawValue }
}

/// Hardware facts for one real phone model. These are fixed facts about the
/// physical product; DeviceLab only *emulates* them (see `emulationNote`).
struct DeviceSpec: Codable, Hashable {
    var manufacturer: String
    var model: String
    var modelCode: String
    var platform: DevicePlatform
    var releaseYear: Int
    var displayInches: Double
    var displayTech: String
    var resolutionWidthPx: Int
    var resolutionHeightPx: Int
    var ppi: Int
    var refreshRateHz: Int
    /// CSS (layout) viewport in portrait, in CSS pixels.
    var cssViewportWidth: Int
    var cssViewportHeight: Int
    /// True when the CSS viewport is our estimate (physical px ÷ typical DPR),
    /// not a value published by the manufacturer.
    var cssViewportEstimated: Bool
    var devicePixelRatio: Double
    var launchOS: String
    var hasHomeButton: Bool
    var cornerRadius: Double

    var resolutionText: String { "\(resolutionWidthPx) × \(resolutionHeightPx) px" }
    var viewportText: String {
        "\(cssViewportWidth) × \(cssViewportHeight) CSS px" + (cssViewportEstimated ? " (est.)" : "")
    }
    var displayText: String { "\(String(format: "%.2f", displayInches))\" \(displayTech), \(ppi) ppi, \(refreshRateHz) Hz" }
    var name: String { "\(manufacturer) \(model)" }

    /// Why this profile cannot be used (for a profile the user typed in), or nil when it is fine.
    var problem: String? {
        if manufacturer.trimmingCharacters(in: .whitespaces).isEmpty || model.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter the maker and the model." }
        if !(240...1400).contains(cssViewportWidth) || !(320...3000).contains(cssViewportHeight) { return "The viewport must be 240–1400 wide and 320–3000 high (CSS pixels)." }
        if !(1.0...5.0).contains(devicePixelRatio) { return "The pixel ratio must be between 1 and 5." }
        if resolutionWidthPx < cssViewportWidth || resolutionHeightPx < cssViewportHeight { return "The screen resolution cannot be smaller than the viewport." }
        if modelCode.contains(where: { !($0.isLetter || $0.isNumber || " -_./".contains($0)) }) { return "The model code may only have letters, digits, spaces and - _ . /" }
        return nil
    }
}

enum BrowserProfile: String, Codable, CaseIterable, Identifiable {
    case safari = "Safari"
    case chrome = "Chrome"
    case samsungInternet = "Samsung Internet"
    case custom = "Custom"
    var id: String { rawValue }
}

/// Network behaviour a device environment can apply. Every option is enforced
/// for real through WebKit content rules (no fake throttling is claimed).
enum NetworkProfile: String, Codable, CaseIterable, Identifiable {
    case standard = "Standard"
    case blockImages = "Block images & media"
    case blockThirdParty = "Block third-party requests"
    case offline = "Offline"
    var id: String { rawValue }

    var explanation: String {
        switch self {
        case .standard: return "Normal network access."
        case .blockImages: return "Images, media and fonts are blocked by a WebKit content rule (simulates a data-saver user)."
        case .blockThirdParty: return "Requests to other domains than the page are blocked by a WebKit content rule."
        case .offline: return "Every web request is blocked by a WebKit content rule."
        }
    }

    /// WebKit content-blocker JSON, or nil for no rules.
    var contentRules: String? {
        switch self {
        case .standard: return nil
        case .blockImages:
            return #"[{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]"#
        case .blockThirdParty:
            return #"[{"trigger":{"url-filter":".*","load-type":["third-party"]},"action":{"type":"block"}}]"#
        case .offline:
            return #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#
        }
    }
}

enum TestingProfile: String, Codable, CaseIterable, Identifiable {
    case quick = "Quick"
    case standard = "Standard"
    case thorough = "Thorough"
    var id: String { rawValue }

    var loadTimeout: TimeInterval {
        switch self { case .quick: return 15; case .standard: return 30; case .thorough: return 45 }
    }
    /// How many same-site links the navigation test checks.
    var linksToCheck: Int {
        switch self { case .quick: return 0; case .standard: return 5; case .thorough: return 15 }
    }
}

enum Orientation: String, Codable, CaseIterable, Identifiable {
    case portrait = "Portrait"
    case landscape = "Landscape"
    var id: String { rawValue }
}

/// A *simulated* location. It changes what web pages see through JavaScript
/// (geolocation, language, time zone). It never changes the phone's real GPS,
/// IP address or network route, and the UI always labels it as simulated.
struct LocationConfig: Codable, Hashable {
    var country: String
    var region: String
    var city: String
    var timeZoneID: String
    var language: String   // BCP-47 language tag, e.g. "en-US"
    var locale: String     // e.g. "en_US"
    var latitude: Double
    var longitude: Double
    var accuracyMeters: Double

    var summary: String { "\(city), \(region), \(country)" }

    static let presets: [LocationConfig] = [
        LocationConfig(country: "United States", region: "California", city: "San Francisco", timeZoneID: "America/Los_Angeles", language: "en-US", locale: "en_US", latitude: 37.7749, longitude: -122.4194, accuracyMeters: 30),
        LocationConfig(country: "United States", region: "New York", city: "New York", timeZoneID: "America/New_York", language: "en-US", locale: "en_US", latitude: 40.7128, longitude: -74.0060, accuracyMeters: 30),
        LocationConfig(country: "United Kingdom", region: "England", city: "London", timeZoneID: "Europe/London", language: "en-GB", locale: "en_GB", latitude: 51.5074, longitude: -0.1278, accuracyMeters: 30),
        LocationConfig(country: "Germany", region: "Berlin", city: "Berlin", timeZoneID: "Europe/Berlin", language: "de-DE", locale: "de_DE", latitude: 52.5200, longitude: 13.4050, accuracyMeters: 30),
        LocationConfig(country: "India", region: "Maharashtra", city: "Mumbai", timeZoneID: "Asia/Kolkata", language: "hi-IN", locale: "hi_IN", latitude: 19.0760, longitude: 72.8777, accuracyMeters: 30),
        LocationConfig(country: "Japan", region: "Tokyo", city: "Tokyo", timeZoneID: "Asia/Tokyo", language: "ja-JP", locale: "ja_JP", latitude: 35.6762, longitude: 139.6503, accuracyMeters: 30),
        LocationConfig(country: "Brazil", region: "São Paulo", city: "São Paulo", timeZoneID: "America/Sao_Paulo", language: "pt-BR", locale: "pt_BR", latitude: -23.5505, longitude: -46.6333, accuracyMeters: 30),
        LocationConfig(country: "China", region: "Guangdong", city: "Shenzhen", timeZoneID: "Asia/Shanghai", language: "zh-CN", locale: "zh_CN", latitude: 22.5431, longitude: 114.0579, accuracyMeters: 30),
        LocationConfig(country: "South Korea", region: "Seoul", city: "Seoul", timeZoneID: "Asia/Seoul", language: "ko-KR", locale: "ko_KR", latitude: 37.5665, longitude: 126.9780, accuracyMeters: 30),
        LocationConfig(country: "Australia", region: "New South Wales", city: "Sydney", timeZoneID: "Australia/Sydney", language: "en-AU", locale: "en_AU", latitude: -33.8688, longitude: 151.2093, accuracyMeters: 30),
    ]
}

enum DeviceCatalog {
    /// The five required models. Panel and resolution figures are the
    /// manufacturers' published specs; CSS viewports for the Android phones are
    /// estimates (physical px ÷ typical device pixel ratio) and are flagged.
    static let specs: [DeviceSpec] = [
        DeviceSpec(manufacturer: "Apple", model: "iPhone 8", modelCode: "A1905", platform: .iOS, releaseYear: 2017,
                   displayInches: 4.7, displayTech: "Retina HD LCD", resolutionWidthPx: 750, resolutionHeightPx: 1334, ppi: 326, refreshRateHz: 60,
                   cssViewportWidth: 375, cssViewportHeight: 667, cssViewportEstimated: false, devicePixelRatio: 2,
                   launchOS: "iOS 11 (max iOS 16)", hasHomeButton: true, cornerRadius: 0),
        DeviceSpec(manufacturer: "Samsung", model: "Galaxy S25 Ultra", modelCode: "SM-S938B", platform: .android, releaseYear: 2025,
                   displayInches: 6.9, displayTech: "Dynamic AMOLED 2X", resolutionWidthPx: 1440, resolutionHeightPx: 3120, ppi: 498, refreshRateHz: 120,
                   cssViewportWidth: 384, cssViewportHeight: 832, cssViewportEstimated: true, devicePixelRatio: 3.75,
                   launchOS: "Android 15 (One UI 7)", hasHomeButton: false, cornerRadius: 18),
        DeviceSpec(manufacturer: "vivo", model: "X200 Pro", modelCode: "V2413", platform: .android, releaseYear: 2024,
                   displayInches: 6.78, displayTech: "AMOLED", resolutionWidthPx: 1260, resolutionHeightPx: 2800, ppi: 452, refreshRateHz: 120,
                   cssViewportWidth: 420, cssViewportHeight: 933, cssViewportEstimated: true, devicePixelRatio: 3,
                   launchOS: "Android 15 (Funtouch OS 15 / OriginOS 5)", hasHomeButton: false, cornerRadius: 30),
        DeviceSpec(manufacturer: "Google", model: "Pixel 9 Pro", modelCode: "GR83Y", platform: .android, releaseYear: 2024,
                   displayInches: 6.3, displayTech: "Super Actua LTPO OLED", resolutionWidthPx: 1280, resolutionHeightPx: 2856, ppi: 495, refreshRateHz: 120,
                   cssViewportWidth: 427, cssViewportHeight: 952, cssViewportEstimated: true, devicePixelRatio: 3,
                   launchOS: "Android 14", hasHomeButton: false, cornerRadius: 34),
        DeviceSpec(manufacturer: "Xiaomi", model: "15 Ultra", modelCode: "25010PN30G", platform: .android, releaseYear: 2025,
                   displayInches: 6.73, displayTech: "LTPO AMOLED", resolutionWidthPx: 1440, resolutionHeightPx: 3200, ppi: 522, refreshRateHz: 120,
                   cssViewportWidth: 411, cssViewportHeight: 914, cssViewportEstimated: true, devicePixelRatio: 3.5,
                   launchOS: "Android 15 (HyperOS 2)", hasHomeButton: false, cornerRadius: 28),
    ]

    /// More phone profiles a device can use (Device settings → Device profile). Panel and resolution figures are the
    /// makers' published specifications; every CSS viewport here is an estimate (screen pixels ÷ typical pixel ratio)
    /// and is flagged as one. A profile is a description for simulation: it never makes a device the physical phone.
    static let moreProfiles: [DeviceSpec] = [
        DeviceSpec(manufacturer: "Samsung", model: "Galaxy S24", modelCode: "SM-S921B", platform: .android, releaseYear: 2024,
                   displayInches: 6.2, displayTech: "Dynamic AMOLED 2X", resolutionWidthPx: 1080, resolutionHeightPx: 2340, ppi: 416, refreshRateHz: 120,
                   cssViewportWidth: 360, cssViewportHeight: 780, cssViewportEstimated: true, devicePixelRatio: 3,
                   launchOS: "Android 14 (One UI 6.1)", hasHomeButton: false, cornerRadius: 26),
        DeviceSpec(manufacturer: "Samsung", model: "Galaxy A55 5G", modelCode: "SM-A556B", platform: .android, releaseYear: 2024,
                   displayInches: 6.6, displayTech: "Super AMOLED", resolutionWidthPx: 1080, resolutionHeightPx: 2340, ppi: 390, refreshRateHz: 120,
                   cssViewportWidth: 384, cssViewportHeight: 832, cssViewportEstimated: true, devicePixelRatio: 2.8125,
                   launchOS: "Android 14 (One UI 6.1)", hasHomeButton: false, cornerRadius: 24),
        DeviceSpec(manufacturer: "vivo", model: "V40", modelCode: "V2348", platform: .android, releaseYear: 2024,
                   displayInches: 6.78, displayTech: "AMOLED", resolutionWidthPx: 1260, resolutionHeightPx: 2800, ppi: 453, refreshRateHz: 120,
                   cssViewportWidth: 420, cssViewportHeight: 933, cssViewportEstimated: true, devicePixelRatio: 3,
                   launchOS: "Android 14 (Funtouch OS 14)", hasHomeButton: false, cornerRadius: 30),
        DeviceSpec(manufacturer: "Google", model: "Pixel 8", modelCode: "GKWS6", platform: .android, releaseYear: 2023,
                   displayInches: 6.2, displayTech: "Actua OLED", resolutionWidthPx: 1080, resolutionHeightPx: 2400, ppi: 428, refreshRateHz: 120,
                   cssViewportWidth: 412, cssViewportHeight: 915, cssViewportEstimated: true, devicePixelRatio: 2.625,
                   launchOS: "Android 14", hasHomeButton: false, cornerRadius: 30),
        DeviceSpec(manufacturer: "Google", model: "Pixel 7", modelCode: "GVU6C", platform: .android, releaseYear: 2022,
                   displayInches: 6.3, displayTech: "OLED", resolutionWidthPx: 1080, resolutionHeightPx: 2400, ppi: 416, refreshRateHz: 90,
                   cssViewportWidth: 412, cssViewportHeight: 915, cssViewportEstimated: true, devicePixelRatio: 2.625,
                   launchOS: "Android 13", hasHomeButton: false, cornerRadius: 28),
        DeviceSpec(manufacturer: "Xiaomi", model: "14", modelCode: "23127PN0CG", platform: .android, releaseYear: 2023,
                   displayInches: 6.36, displayTech: "LTPO AMOLED", resolutionWidthPx: 1200, resolutionHeightPx: 2670, ppi: 460, refreshRateHz: 120,
                   cssViewportWidth: 400, cssViewportHeight: 890, cssViewportEstimated: true, devicePixelRatio: 3,
                   launchOS: "Android 14 (HyperOS)", hasHomeButton: false, cornerRadius: 28),
        DeviceSpec(manufacturer: "OnePlus", model: "13", modelCode: "CPH2653", platform: .android, releaseYear: 2024,
                   displayInches: 6.82, displayTech: "LTPO AMOLED", resolutionWidthPx: 1440, resolutionHeightPx: 3168, ppi: 510, refreshRateHz: 120,
                   cssViewportWidth: 411, cssViewportHeight: 905, cssViewportEstimated: true, devicePixelRatio: 3.5,
                   launchOS: "Android 15 (OxygenOS 15)", hasHomeButton: false, cornerRadius: 30),
    ]

    /// Every ready-made profile: the five standard devices first, then the others.
    static var profileLibrary: [DeviceSpec] { specs + moreProfiles }

    /// The tag in the user agent when a device simulates nothing: this iPhone's own WebKit identity is sent,
    /// with this tag so the site's owner can still recognise DeviceLab test traffic.
    static func ownEngineTag(deviceID: Int) -> String {
        "DeviceLab-Test/1.0 (+automated-testing; own-engine; device \(deviceID))"
    }

    static let chromeVersion = "131.0.0.0"

    static func userAgent(spec: DeviceSpec, osVersion: String, browser: BrowserProfile) -> String {
        switch spec.platform {
        case .iOS:
            // iPhone 8 tops out at iOS 16; WebKit UA keeps the 605.1.15 freeze.
            let ios = osVersion.replacingOccurrences(of: ".", with: "_")
            if browser == .chrome {
                return "Mozilla/5.0 (iPhone; CPU iPhone OS \(ios) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/\(chromeVersion) Mobile/15E148 Safari/604.1"
            }
            return "Mozilla/5.0 (iPhone; CPU iPhone OS \(ios) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"
        case .android:
            let major = osVersion.split(separator: ".").first.map(String.init) ?? osVersion
            if browser == .samsungInternet {
                return "Mozilla/5.0 (Linux; Android \(major); \(spec.modelCode)) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/27.0 Chrome/125.0.0.0 Mobile Safari/537.36"
            }
            // Chrome on Android sends the reduced UA ("Android 10; K") since Chrome 110.
            return "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(chromeVersion) Mobile Safari/537.36"
        }
    }

    static func defaultOS(for spec: DeviceSpec) -> String {
        if spec.platform == .iOS { return "16.7" }
        // The Android version the phone was launched with, when the profile names one ("Android 14 (One UI 6.1)").
        let words = spec.launchOS.split(separator: " ")
        if words.count >= 2, words[0] == "Android", let major = Int(words[1]), (5...30).contains(major), !specs.contains(spec) { return String(major) }
        return "15"
    }

    static func defaultBrowser(for spec: DeviceSpec) -> BrowserProfile {
        if spec.platform == .iOS { return .safari }
        return spec.manufacturer == "Samsung" ? .samsungInternet : .chrome
    }

    static func browsers(for platform: DevicePlatform) -> [BrowserProfile] {
        platform == .iOS ? [.safari, .chrome, .custom] : [.chrome, .samsungInternet, .custom]
    }

    /// Tag appended to every user agent so site owners can identify and filter
    /// DeviceLab test traffic. It cannot be turned off.
    static let testTrafficTag = "DeviceLab-Test/1.0 (+automated-testing; emulated-device)"

    /// The tag appended to every device's user agent. It names the emulated device so a site
    /// owner can tell the five environments apart (several Chrome profiles otherwise send the
    /// identical reduced UA "Android 10; K").
    static func trafficTag(deviceID: Int, model: String) -> String {
        let safe = model.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "." || $0 == "-" }
        return "DeviceLab-Test/1.0 (+automated-testing; emulated-device; device \(deviceID); \(safe))"
    }

    /// The tag added to a real device's own user agent (real browser engine, custom kind).
    static func realTrafficTag(deviceID: Int) -> String {
        "DeviceLab-Test/1.0 (+automated-testing; real-browser; device \(deviceID))"
    }

    static let emulationNote = "Emulated device: the page runs in Apple WebKit on this iPhone with this phone's screen size, user agent and settings. It is not the real phone, and Android profiles do not use Chrome's Blink engine."
}
