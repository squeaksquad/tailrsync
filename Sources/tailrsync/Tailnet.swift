import Foundation

struct Peer: Identifiable, Hashable {
    let id: String      // MagicDNS short name, e.g. "m2max-mbp"
    let os: String
    let online: Bool
    var dnsName = ""
    var ips: [String] = []

    /// Every name the machine might appear under in ~/.ssh/config.
    var names: [String] { [id, dnsName] + ips }
}

/// Tailnet machines (from `tailscale status`) plus hand-added SSH hosts/aliases.
@MainActor
final class Tailnet: ObservableObject {
    @Published var peers: [Peer] = []
    @Published var customHosts: [String] = UserDefaults.standard.stringArray(forKey: "customHosts") ?? []
    @Published var error: String?
    /// Per-host connection description from `tailscale ping`.
    @Published var link: [String: LinkState] = [:]

    enum LinkState: Equatable {
        case checking, direct(String), relayed(String), unreachable

        var label: String {
            switch self {
            case .checking: return "checking…"
            case .direct(let t): return "direct · \(t)"
            case .relayed(let t): return "relayed · \(t)"
            case .unreachable: return "unreachable"
            }
        }
    }

    func refresh() async {
        guard let ts = Tools.tailscale else {
            error = "Tailscale CLI not found."
            return
        }
        let r = await runCommand(ts, ["status", "--json"])
        guard r.status == 0,
              let data = r.out.joined(separator: "\n").data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            error = r.errorText.isEmpty ? "tailscale status failed." : r.errorText
            return
        }
        let raw = json["Peer"] as? [String: [String: Any]] ?? [:]
        peers = raw.values.compactMap { p -> Peer? in
            let dns = p["DNSName"] as? String ?? ""
            let name = dns.split(separator: ".").first.map(String.init) ?? (p["HostName"] as? String ?? "")
            guard !name.isEmpty else { return nil }
            return Peer(id: name, os: p["OS"] as? String ?? "", online: p["Online"] as? Bool ?? false,
                        dnsName: dns, ips: p["TailscaleIPs"] as? [String] ?? [])
        }
        .sorted { ($0.online ? 0 : 1, $0.id) < ($1.online ? 0 : 1, $1.id) }
        error = nil
    }

    func isCustom(_ host: String) -> Bool { customHosts.contains(host) }

    func addCustom(_ host: String) {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty, !customHosts.contains(h) else { return }
        customHosts.append(h)
        UserDefaults.standard.set(customHosts, forKey: "customHosts")
    }

    func removeCustom(_ host: String) {
        customHosts.removeAll { $0 == host }
        UserDefaults.standard.set(customHosts, forKey: "customHosts")
    }

    /// Checks whether traffic to the host goes direct or through a DERP relay.
    func ping(_ host: String) async {
        guard let ts = Tools.tailscale else { return }
        link[host] = .checking
        let r = await runCommand(ts, ["ping", "-c", "1", "--timeout", "3s", host])
        let text = (r.out + r.err).joined(separator: "\n")
        // e.g. "pong from m2max-mbp (100.x) via 192.168.1.20:41641 in 4ms"
        //      "pong from m2max-mbp (100.x) via DERP(nyc) in 38ms"
        guard let via = text.range(of: #"via (\S+) in (\S+)"#, options: .regularExpression) else {
            link[host] = .unreachable
            return
        }
        let parts = text[via].split(separator: " ")
        let time = parts.count >= 4 ? String(parts[3]) : ""
        link[host] = parts[1].hasPrefix("DERP") ? .relayed(time) : .direct(time)
    }
}
