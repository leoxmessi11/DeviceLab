import SwiftUI

/// Device Identity Simulation: what a device's profile changes for a website, what stays this iPhone's
/// real value, what needs a real Android engine, and where pages can run instead.
struct DeviceIdentityView: View {
    var config: EnvironmentConfig
    /// The page open in the device, to say whether simulation applies to it.
    var pageURL: URL?
    var authorized: [String] = []
    /// What the device's connected real browser is, if one is connected.
    var connected: ExecutionKind?

    private var applies: Bool {
        guard config.identitySimulationOn else { return false }
        guard let host = pageURL?.host, !host.isEmpty else { return true }
        return IdentityScope.allows(host: host, authorized: authorized)
    }

    private var plan: IdentityPlan {
        let reason = !config.identitySimulationOn ? "Device identity simulation is switched off for this device."
            : (applies ? "" : "\(pageURL?.host ?? "This site") is not on your authorized-domains list.")
        return IdentityPlan.builtIn(config, simulationOn: applies, offReason: reason)
    }

    var body: some View {
        List {
            Section {
                Label(plan.statement, systemImage: applies ? "iphone.gen3.radiowaves.left.and.right" : "iphone.slash")
                    .font(.callout)
                Text(IdentityScope.explanation).font(.caption).foregroundStyle(.secondary)
            } header: { Text("Device \(config.id) · \(plan.profileName)") }

            group("Simulated", "wand.and.stars", plan.simulated,
                  footer: "A page reads the profile's value. Every one of these is a simulation, and the user agent says so with the DeviceLab test tag.")
            group("Real values of this iPhone (not simulated)", "iphone", plan.real,
                  footer: "DeviceLab leaves these alone. A page reads what this iPhone really has.")
            group("Needs a real Android browser engine", "exclamationmark.triangle", plan.needsAndroid,
                  footer: "These cannot be set in WebKit, and DeviceLab does not fake them. The built-in browser is never reported as Android Chrome. Use one of the real backends below.")

            Section {
                ForEach(IdentityBackend.all) { backend in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(backend.title).font(.subheadline.weight(.semibold))
                            Spacer()
                            if backend.kind == (connected ?? .emulated) {
                                Text(connected == nil && backend.kind == .emulated ? "In use" : "Connected").font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7).padding(.vertical, 2).background(Color.green.opacity(0.18), in: Capsule())
                            }
                        }
                        Text(backend.engine).font(.caption)
                        Text("\(backend.genuineAndroidEngine ? "Real Android engine" : "Not an Android engine") · \(backend.physicalHardware ? "physical hardware" : "not physical hardware")")
                            .font(.caption2.weight(.medium)).foregroundStyle(backend.genuineAndroidEngine ? Color.green : Color.secondary)
                        Text(backend.activation).font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Where this device's pages can run")
            } footer: {
                Text("The profile stays the same whichever one you use. Real browsers and phones are linked under Device settings → Real browser engine, or through the DeviceLab Bridge on your computer (Docs/BRIDGE.md).")
            }
        }
        .navigationTitle("Device identity")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func group(_ title: String, _ image: String, _ list: [IdentityProperty], footer: String) -> some View {
        if !list.isEmpty {
            Section {
                ForEach(list) { property in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(property.name).font(.subheadline.weight(.medium))
                        Text("Website sees: \(property.websiteSees)").font(.caption).textSelection(.enabled)
                        if property.profileValue != property.websiteSees {
                            Text("Profile: \(property.profileValue)").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(property.how).font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Label(title, systemImage: image)
            } footer: { Text(footer) }
        }
    }
}

/// Shown above the page when the device simulates nothing for the site that is open.
struct IdentityOffBanner: View {
    var reason: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "iphone.slash")
            Text("\(reason) The page sees this iPhone's own WebKit (with the DeviceLab test tag), drawn at the profile's size. Add the site under Privacy → Authorized domains if you own it or have permission to test it.")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
        .padding(.horizontal)
        .accessibilityIdentifier("identity-off-banner")
    }
}
