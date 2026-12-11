# App Store compliance report: DeviceLab

Status: **prepared for submission, not submitted, not approved.** Apple has not reviewed this app. Nothing in this
report means approval. Only App Review can decide.

Sources: Apple's App Review Guidelines (https://developer.apple.com/app-store/review/guidelines/), Human Interface
Guidelines, App Privacy Details, and "Describing use of required reason API" (privacy manifests). Checked December 2026.
Guideline numbers below are as published on that page; check the live page again right before you submit, because
Apple updates it several times a year.

## 1. Guideline-by-guideline review

| Guideline | What it requires | How DeviceLab meets it | Risk |
|---|---|---|---|
| 1.1 / age rating | Correct age rating | The app has a full web browser, so answer **"Unrestricted Web Access: Yes"** in the age-rating questions (this gives the highest rating). | Low if answered honestly |
| 2.1 App completeness | Reviewer can use every feature | Everything except Claude works with no account or key. Claude needs the user's own Anthropic API key, so give App Review a test key with a low spending limit in the Review Notes (see section 4). | **Medium** if no key is given |
| 2.3 Accurate metadata | No false claims | Description and screenshots say "emulated" and "simulated location", never "real devices". | Low |
| 2.3.10 / 5.2.5 | Don't misuse Apple or other trademarks | Phone names are used only to describe which device a profile emulates. No maker logos, and no Apple or other brand names in the app name, icon or subtitle. | Low–medium (keep names out of the app name) |
| 2.5.1 Public APIs | Only public APIs | Only public SwiftUI, WebKit, CryptoKit, Security, Charts and ReplayKit APIs. No private APIs, no third-party SDKs. | Low |
| 2.5.2 No downloaded code | Don't download or run code that changes the app | No remote code. JavaScript runs only inside WebKit pages, which is allowed. | Low |
| 2.5.4 Background | Background modes only for their purpose | No background modes. Sessions pause in the background. | None |
| 2.5.6 Web browsing | Apps that browse the web must use WebKit | Every device is a `WKWebView`. Android profiles are WebKit with a Chrome or Samsung user agent, and the app says so. | Low |
| 2.5.14 Recording | Explicit consent and a visible sign when recording | ReplayKit shows the iOS consent prompt and the system recording indicator. Only DeviceLab's own screen is recorded. No microphone. | Low |
| 3.1.1 In-App Purchase | Digital features sold in the app must use IAP | Nothing is sold. The user brings their own Anthropic API key and pays Anthropic directly. No link or button sends users to buy anything. | Low–medium (some reviewers ask about this; explain it in the notes) |
| 4.3 / 5.4 Proxies and VPN | VPN apps must use NEVPNManager and be offered by an organization | No VPN is created. A device can use a proxy **you** enter, only for its own web views (WebKit's per-data-store proxy setting). No system-wide traffic is routed. Proxy passwords stay on the phone, encrypted. | Low (explain it in the notes) |
| 2.5.6 / 4.7 Remote browser | Web browsing inside the app must use WebKit | The optional real browser does not run inside the app. It runs on the user's own computer or service; the app only shows its pictures and sends standard WebDriver commands. No other engine is embedded. | Low (explain it in the notes) |
| 4.2 Minimum functionality | More than a repackaged website | A native app with five browser engines, test engine, reports and an AI control layer. | Low |
| 4.7 / 4.7.x | Mini apps, game streaming, emulators | Doesn't run software emulators or mini-app stores. "Emulation" here means browser settings, not running another OS. | Low (say this in the notes) |
| 5.1.1 Data collection | Privacy policy in-app and on the store page; ask only for data you need | In-app policy (Privacy → Privacy policy). **You must also host it at a public URL** for App Store Connect. No sign-in, no personal data asked for. | Medium until the URL exists |
| 5.1.1(v) Account deletion | Apps with accounts must offer deletion | No accounts. "Delete everything and reset" is provided anyway. | None |
| 5.1.2(i) Data use and sharing, third-party AI | Clearly say what personal data goes to third parties, **including third-party AI**, and get explicit permission first | Claude stays off until the user opens the disclosure (what is sent, to Anthropic, why, what is not sent) and taps **Allow**. Permission can be withdrawn. Usage counter shown. | Low |
| 5.1.2 Tracking / ATT | No tracking without ATT | No tracking, no ads, no IDFA. `NSPrivacyTracking = false`. | None |
| 5.1.5 Location | Location only when needed | The app **does not use Location Services** and asks for no location permission. "Location" is a value given to web pages only, labelled "simulated". | None |
| 5.2.2 Third-party services | Must be allowed to use the service | Uses Anthropic's public Messages API under the user's own API account and Anthropic's terms. | Low |
| 5.6 Developer conduct | No hidden features, honest review | Nothing is hidden from review. Test traffic identifies itself. Automation is limited to domains the user confirms they may test. No bot-protection evasion and no analytics manipulation. | Low |
| Export compliance | Declare encryption | Only Apple's built-in encryption (HTTPS, CryptoKit to protect the app's own data), so `ITSAppUsesNonExemptEncryption = false`. Confirm this on the App Store Connect export questions. | Low |

## 2. Features changed for compliance (closest compliant version)

| Requested | Problem | What was built instead |
|---|---|---|
| Playwright, Chromium, Docker inside the app | 2.5.2 and 2.5.6 | WebKit-based emulation; the docs explain where a real-engine desktop runner would fit |
| Change a device's location | Faking a real location could mislead sites; 5.1.5 | Location simulated only inside each device's pages, always labelled, IP and GPS untouched |
| "Traffic testing" | 5.6 and misuse risk | Tests run only on domains the user confirms they own or may test; every request carries a DeviceLab tag; link checks are capped (≤15) |
| Screen recording | 2.5.14 | ReplayKit with the system consent prompt, own screen only |
| Claude control | 5.1.2(i) | Explicit opt-in disclosure, per-capability switches, audit log |

## 3. Privacy

### Permissions requested
| Permission | Requested? | Reason |
|---|---|---|
| Location | No | Simulated values only |
| Camera, microphone | Only if a website you test asks for them | `NSCameraUsageDescription` / `NSMicrophoneUsageDescription`. DeviceLab itself never uses them; the keys stop iOS from closing the app when a test page uses a camera input or `getUserMedia`. iOS asks you each time |
| Photos, contacts | No | Not needed. Screenshots, recordings and downloads are shared with the Share sheet, which needs no permission |
| Local network | Only if you open a site on your own network | `NSLocalNetworkUsageDescription`: to test a site running on your own computer on the same Wi-Fi |
| Screen recording | Asked by iOS each time you record | ReplayKit system prompt |
| Tracking (ATT) | No | No tracking |

### Privacy manifest (`Sources/DeviceLab/Resources/PrivacyInfo.xcprivacy`)
- `NSPrivacyTracking`: false; no tracking domains.
- Required-reason APIs: **UserDefaults → CA92.1** (the appearance setting); **File timestamp → C617.1**
  (`attributesOfItem` is used to show sizes of the app's own files on the Privacy screen).
- Collected data: Other User Content (Claude commands sent to Anthropic), not linked, not used for tracking,
  App Functionality.
- Note: xtool builds the package as a SwiftPM target, so the manifest ships inside the target's resource bundle. Before
  submitting, build once in Xcode and use **Product → Generate Privacy Report** to confirm Apple sees it. If not,
  also copy the file to the app bundle's top level.

### App Privacy ("nutrition label") answers for App Store Connect
- Data used to track you: **None**.
- Data linked to you: **None**.
- Data not linked to you: **User Content → Other User Content**, purpose **App Functionality**. This covers commands,
  test results and page addresses sent to Anthropic, and only applies when the user turns Claude on.
- If you decide Anthropic processing under the user's own key isn't "collection", you could answer "Data Not
  Collected". The conservative answer above is recommended.

### Security
AES-256-GCM encryption of the app's data file (settings, results, audit log, commands; key in Keychain, this device
only), iOS Data Protection on all files (screenshots, reports, recordings and downloads are ordinary protected files),
no iCloud or computer backups of the app's folder, HTTPS only for the API, and no secrets in code or logs. `NSAllowsArbitraryLoadsInWebContent` is on so users can test their own
`http://` sites. It applies to web content only; the app's own API calls stay HTTPS-only. Explain this in the notes if asked.

## 4. App Review notes (paste into App Store Connect)

```
DeviceLab is a website-testing tool for web developers. It opens up to five browser sessions on the iPhone,
each emulating a phone's screen size and user agent (all use WebKit, as required by 2.5.6), and runs layout,
error and performance checks on websites the user owns. Locations shown are simulated values given to web
pages only; the app does not use Location Services.

How to test without an account:
1. Privacy tab > Authorized domains: add "example.com", tick the permission box, tap Add.
2. Devices > Device 1 > Start session > type example.com in the address bar.
3. Tests tab > enter https://example.com/ > Run compatibility test.

Optional Claude features (Anthropic's AI) are off by default. To try them: Privacy > Claude > Review and
allow > paste this test API key: <PUT A TEMPORARY KEY WITH A LOW SPENDING LIMIT HERE>. Then open the Claude
tab and type "Show me which devices are active". The user pays Anthropic directly with their own key; nothing
is sold in the app. Before any data is sent to Anthropic, the user sees what is shared and must allow it
(5.1.2(i)).

Test traffic is labelled with the user agent tag "DeviceLab-Test/1.0". Automated tests only run on domains the
user confirms they own or have permission to test.
```

## 5. Store listing draft

- **Name**: DeviceLab: Mobile Web Tester (avoid "iPhone", "Samsung" and other brand names in the name and subtitle)
- **Subtitle**: Test your site on 5 phone sizes
- **Keywords**: web,developer,responsive,viewport,qa,testing,user agent,layout,debug,website
- **Description**:

```
Test how your website behaves on five emulated phone profiles at once, from one dashboard.

• Five separate browser sessions with their own cookies and storage, each emulating a phone's screen size,
  user agent and settings (iPhone 8, Galaxy S25 Ultra, vivo X200 Pro, Pixel 9 Pro and Xiaomi 15 Ultra sizes).
• Real browsing: address bar, tabs, forms, scrolling, screenshots and screen recording.
• One-tap compatibility tests: layout overflow, tap-target size, small text, form labels, broken links,
  JavaScript errors, load timing and screenshot comparisons, with shareable reports.
• Simulated location, language and time zone per profile for testing localized pages.
• Optional Claude AI control: type "Run the homepage test on all devices" and watch each step. Uses your own
  Anthropic API key, and only after you allow it.
• Private by design: no account, no tracking, encrypted on-device storage, clear delete controls.

Profiles are emulations that run in Apple's WebKit on your iPhone. They are not the physical devices and do
not use other browsers' engines. Test only websites you own or have permission to test.
```

- **Screenshots required**: 6.9-inch iPhone set (1320×2868). The app also runs on iPad (iOS 17+), so you need a 13-inch iPad set too, unless you limit the app to iPhone.
  Suggested five: Dashboard, Devices list, Device screen with a site loaded, Test run with screenshot comparison,
  Claude chat with tool steps. **These must be real captures from the running app.** None are included here,
  because the app can't be built or run in this cloud environment.

## 6. Pre-submission checklist

- [x] Builds with Xcode 16 for the iOS Simulator with no errors, and the QA suite passes (see TESTING.md). Still to do: build with `xtool dev` for your iPhone
- [ ] Run the on-device checklist in TESTING.md on iOS 17 and on the newest iOS
- [ ] Generate the privacy report in Xcode; confirm the manifest is found
- [ ] Host the privacy policy (text in `PrivacyView.swift` → `PrivacyPolicyView.text`) and add the URL and a support URL
- [ ] Answer the App Privacy questions as in section 3
- [ ] Age rating: Unrestricted Web Access = Yes
- [ ] Export compliance: uses only exempt encryption
- [ ] Add a temporary Anthropic API key with a spending limit to the Review Notes; revoke it after review
- [ ] Capture real screenshots; check the store text against the final app
- [ ] Set the bundle ID (`xtool.yml`) to one registered in your paid Apple Developer account (free accounts can't
      publish to the App Store)
- [ ] App icon: add `iconPath` in `xtool.yml` (a 1024×1024 PNG), which App Store submission requires

## 7. Possible rejection reasons and answers

1. **"We couldn't test Claude"** (2.1) → provide the test key in the notes.
2. **"Your app is an emulator" or "spoofs devices"** (4.7, 2.3) → explain these are browser viewport and user-agent
   profiles, like Safari's Web Inspector responsive mode; all labelled as emulated.
3. **"Third-party trademarks"** (5.2.1) → device names are used only to describe compatibility targets; remove
   them from the description if asked and keep them inside the app.
4. **"Missing privacy policy URL"** (5.1.1) → host the policy.
5. **"External purchase or API key"** (3.1.1) → nothing is sold; the key is for the user's own Anthropic account,
   like any developer tool.
6. **"NSAllowsArbitraryLoadsInWebContent justification"** → needed to test local and `http` development sites; web
   content only.
