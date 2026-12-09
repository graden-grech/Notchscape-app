import Foundation

private actor ProbeRecorder {
    private(set) var endpoints: [String] = []
    func record(_ endpoint: String) { endpoints.append(endpoint) }
}

@main struct HomeAssistantEndpointPolicyTests {
    static func main() async throws {
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message)
            checks += 1
        }

        check(HomeAssistantEndpointPolicy.normalize(" HTTPS://HomeAssistant.Local:443/ ") == "https://homeassistant.local",
              "scheme/host are canonicalized and default HTTPS port/root path are removed")
        check(HomeAssistantEndpointPolicy.normalize("https://HA.Local:8123/") == "https://ha.local:8123",
              "nondefault port is preserved")
        check(HomeAssistantEndpointPolicy.normalize("https://[2001:DB8::1]:8123/") == "https://[2001:db8::1]:8123",
              "IPv6 literal and port survive canonicalization")
        check(HomeAssistantEndpointPolicy.normalize("https://[::1]:443") == "https://[::1]",
              "IPv6 default port is removed")

        for (address, expected) in [
            ("http://192.168.1.5:8123", "http://192.168.1.5:8123"),
            ("http://100.64.0.1:8123", "http://100.64.0.1:8123"),
            ("http://100.127.255.254:8123", "http://100.127.255.254:8123"),
            ("http://10.0.0.5:80/", "http://10.0.0.5"),
            ("http://172.16.0.5", "http://172.16.0.5"),
            ("http://HOMEASSISTANT.LOCAL:8123", "http://homeassistant.local:8123"),
            ("http://[fd7a:115c:a1e0::1]:8123", "http://[fd7a:115c:a1e0::1]:8123"),
            ("http://[::1]", "http://[::1]")
        ] {
            check(HomeAssistantEndpointPolicy.normalize(address) == expected, "private HTTP address accepted")
        }

        for invalid in [
            "", "   ", "http://ha.example", "http://ha.local.example", "http://192.169.1.5:8123",
            "http://172.32.0.1", "http://100.128.0.1", "http://8.8.8.8", "http://[2001:db8::1]", "ftp://ha.local", "https:///missing-host",
            "https://user:pass@ha.local", "https://ha.local/path", "https://ha.local/api/",
            "https://ha.local?token=secret", "https://ha.local#fragment", "https://ha.local:0",
            "https://ha.local:65536", "https://ha.local:", "https://[::1]:", "https://ha.local/with space"
        ] {
            check(HomeAssistantEndpointPolicy.normalize(invalid) == nil, "unsafe/non-base endpoint rejected: \(invalid)")
        }

        let configured = HomeAssistantEndpointPolicy.candidates(
            primary: "HTTPS://ha.local:443/",
            fallbacks: ["", " https://backup.local:8123/ ", "   "]
        )
        check(configured == ["https://ha.local", "https://backup.local:8123"],
              "empty fallback rows are ignored and configured order is kept")
        check(HomeAssistantEndpointPolicy.candidates(primary: "https://ha.local", fallbacks: []) == ["https://ha.local"],
              "primary-only configuration is supported")
        check(HomeAssistantEndpointPolicy.candidates(primary: "http://ha.example", fallbacks: []) == nil,
              "invalid primary rejects configuration")
        check(HomeAssistantEndpointPolicy.candidates(primary: "https://ha.local", fallbacks: ["https://backup.local/path"]) == nil,
              "invalid fallback rejects configuration")
        check(HomeAssistantEndpointPolicy.candidates(primary: "https://ha.local", fallbacks: ["https://ha.local:443"]) == nil,
              "canonical duplicate primary is rejected")
        check(HomeAssistantEndpointPolicy.candidates(primary: "https://ha.local", fallbacks: ["https://a.local", "https://b.local", "https://c.local", "https://d.local", "https://e.local"]) == nil,
              "more than four nonempty fallbacks is rejected")

        let firstRecorder = ProbeRecorder()
        let first = try await HomeAssistantEndpointPolicy.firstReachable(
            ["https://local.home", "https://remote.home", "https://last.home"]
        ) { endpoint in
            await firstRecorder.record(endpoint)
            return endpoint == "https://remote.home"
        }
        let firstAttempts = await firstRecorder.endpoints
        check(first == "https://remote.home", "first reachable fallback is returned")
        check(firstAttempts == ["https://local.home", "https://remote.home"], "local is tried first and later endpoints stop after success")

        // A fallback succeeding once never becomes a sticky preference. A
        // later attempt starts at Local again and stops immediately if healthy.
        let recoveredLocalRecorder = ProbeRecorder()
        let recoveredLocal = try await HomeAssistantEndpointPolicy.firstReachable(
            ["https://local.home", "https://remote.home"]
        ) { endpoint in
            await recoveredLocalRecorder.record(endpoint)
            return true
        }
        let recoveredLocalAttempts = await recoveredLocalRecorder.endpoints
        check(recoveredLocal == "https://local.home", "healthy Local is selected after earlier fallback success")
        check(recoveredLocalAttempts == ["https://local.home"], "a healthy Local prevents unnecessary remote probing")

        let allFailedRecorder = ProbeRecorder()
        let none = try await HomeAssistantEndpointPolicy.firstReachable(
            ["https://LOCAL.home:443", "https://local.home", "http://invalid.home", "https://remote.home"]
        ) { endpoint in
            await allFailedRecorder.record(endpoint)
            return false
        }
        let failedAttempts = await allFailedRecorder.endpoints
        check(none == nil, "nil indicates that every valid endpoint failed")
        check(failedAttempts == ["https://local.home", "https://remote.home"], "sequential probe skips invalid and canonical duplicates")

        enum SyntheticProbeError: Error { case expected }
        do {
            _ = try await HomeAssistantEndpointPolicy.firstReachable(["https://local.home"]) { _ in
                throw SyntheticProbeError.expected
            }
            preconditionFailure("probe errors must propagate")
        } catch SyntheticProbeError.expected {
            check(true, "probe errors propagate unchanged")
        }

        let cancelled = Task {
            try await HomeAssistantEndpointPolicy.firstReachable(["https://local.home"]) { _ in false }
        }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            preconditionFailure("cancellation must be honored before probing")
        } catch is CancellationError {
            check(true, "cancellation stops endpoint iteration")
        }

        print("PASS: \(checks) Home Assistant endpoint normalization, fallback validation and sequential failover checks")
    }
}
