import Foundation
import Network

/// Validation and deterministic failover ordering for explicitly configured
/// Home Assistant base endpoints. This policy performs no network I/O.
enum HomeAssistantEndpointPolicy {
    static let maximumFallbacks = 4

    static func normalize(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              !value.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              let parsed = URLComponents(string: value),
              let scheme = parsed.scheme?.lowercased(), ["https", "http"].contains(scheme),
              parsed.user == nil, parsed.password == nil,
              parsed.percentEncodedQuery == nil, parsed.percentEncodedFragment == nil,
              parsed.path.isEmpty || parsed.path == "/",
              let parsedHost = parsed.host, !parsedHost.isEmpty else { return nil }

        // Preserve Foundation's bracketed IPv6 host representation when
        // assigning it to a fresh URLComponents value.
        var host = parsedHost.lowercased()
        guard !host.isEmpty, !host.contains("%"), !host.contains("/") else { return nil }
        if !host.contains(":"), host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, scheme == "https" || permitsPlainHTTP(host) else { return nil }

        if let port = parsed.port, !(1...65_535).contains(port) { return nil }
        // Reject malformed explicit empty ports which URLComponents can expose
        // as a missing numeric port rather than as a parse error.
        let authority = authorityPart(of: value)
        if authority.hasSuffix(":") { return nil }

        var canonical = URLComponents()
        canonical.scheme = scheme
        canonical.host = host
        let defaultPort = scheme == "https" ? 443 : 80
        canonical.port = parsed.port == defaultPort ? nil : parsed.port
        guard let normalized = canonical.string,
              let checked = URLComponents(string: normalized),
              checked.scheme == scheme, checked.host != nil else { return nil }
        return normalized
    }

    /// Returns the canonical primary followed by canonical fallback URLs.
    /// Empty fallback rows are ignored; invalid, duplicate or excess entries
    /// reject the complete configuration.
    static func candidates(primary: String, fallbacks: [String]) -> [String]? {
        guard let normalizedPrimary = normalize(primary) else { return nil }
        var result = [normalizedPrimary]
        var seen: Set<String> = [normalizedPrimary]

        for fallback in fallbacks {
            if fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            guard result.count - 1 < maximumFallbacks,
                  let normalized = normalize(fallback), seen.insert(normalized).inserted else { return nil }
            result.append(normalized)
        }
        return result
    }

    /// Probes validated candidates in the supplied order and returns the first
    /// reachable one. Callers pass the local endpoint first; network policy and
    /// user-visible status remain the caller's responsibility.
    static func firstReachable(_ endpoints: [String],
                               isolation: isolated (any Actor)? = #isolation,
                               probe: (String) async throws -> Bool) async throws -> String? {
        var seen = Set<String>()
        for endpoint in endpoints {
            try Task.checkCancellation()
            guard let normalized = normalize(endpoint), seen.insert(normalized).inserted else { continue }
            let isReachable = try await probe(normalized)
            try Task.checkCancellation()
            if isReachable { return normalized }
        }
        return nil
    }

    private static func permitsPlainHTTP(_ host: String) -> Bool {
        if let address = IPv4Address(host) {
            let bytes = address.rawValue
            switch (bytes[0], bytes[1]) {
            case (10, _), (127, _), (172, 16...31), (192, 168), (100, 64...127):
                return true
            default:
                return false
            }
        }
        let ipv6Host = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        if let address = IPv6Address(ipv6Host) {
            return address.isLoopback || address.rawValue[0] & 0xfe == 0xfc
        }
        return host == "localhost" || (host.hasSuffix(".local") && host.count > ".local".count)
    }

    private static func authorityPart(of value: String) -> String {
        guard let schemeEnd = value.range(of: "://") else { return "" }
        let remainder = value[schemeEnd.upperBound...]
        let end = remainder.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? remainder.endIndex
        return String(remainder[..<end])
    }
}
