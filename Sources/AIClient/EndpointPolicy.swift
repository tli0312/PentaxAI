import Foundation

/// Which server addresses the app may send anything to. By default only
/// addresses on your own network: a local host name, a .local or .lan name,
/// or a private IP address. A public address needs the profile's
/// "Allow a public address" switch, so a typo can't send photos or test
/// results to the internet.
public enum EndpointPolicy {
    public enum Problem: Error, Equatable, CustomStringConvertible {
        case empty
        case notAURL
        case unsupportedScheme(String)
        case publicAddress(String)

        public var description: String {
            switch self {
            case .empty:
                return "No server address is set."
            case .notAURL:
                return "The server address isn't a web address. It should look like \(ServerProfile.exampleServerURL)."
            case .unsupportedScheme(let scheme):
                return "The server address starts with \(scheme):, but only http: and https: work."
            case .publicAddress(let host):
                return "\(host) looks like an address on the internet, not on your own network. Turn on \"Allow a public address\" for this server if that's what you want."
            }
        }
    }

    /// Checks an address from Settings and returns it ready to use: no
    /// trailing slash, and /v1 added when the address has no path at all.
    public static func check(_ text: String, allowPublic: Bool) -> Result<URL, Problem> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard var components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty else { return .failure(.notAURL) }
        guard scheme == "http" || scheme == "https" else { return .failure(.unsupportedScheme(scheme)) }
        if !allowPublic && !isLocal(host: host) { return .failure(.publicAddress(host)) }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.isEmpty { path = "/v1" }
        components.path = path
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { return .failure(.notAURL) }
        return .success(url)
    }

    /// Whether a host name or IP address is on your own network.
    public static func isLocal(host rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" { return true }
        if let v4 = ipv4(host) { return isPrivate(v4) }
        if host.contains(":") { return isPrivateIPv6(host) }
        // A name with no dot is a name on your own network.
        if !host.contains(".") { return true }
        let localSuffixes = [".local", ".lan", ".home", ".home.arpa", ".internal", ".localdomain", ".localhost"]
        return localSuffixes.contains { host.hasSuffix($0) }
    }

    static func ipv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber), let n = Int(part), n <= 255 else { return nil }
            out.append(n)
        }
        return out
    }

    static func isPrivate(_ a: [Int]) -> Bool {
        switch (a[0], a[1]) {
        case (10, _), (127, _): return true
        case (172, 16...31): return true
        case (192, 168): return true
        case (169, 254): return true
        // Shared address space, used by Tailscale and some home routers.
        case (100, 64...127): return true
        default: return false
        }
    }

    static func isPrivateIPv6(_ host: String) -> Bool {
        let h = host.split(separator: "%").first.map(String.init) ?? host
        if h == "::1" { return true }
        // Unique local (fc00::/7) and link-local (fe80::/10).
        return h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe8") || h.hasPrefix("fe9")
            || h.hasPrefix("fea") || h.hasPrefix("feb")
    }
}
