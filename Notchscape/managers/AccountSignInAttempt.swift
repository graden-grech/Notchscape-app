import Foundation

/// A display hint only. Never use the subject prefix to grant permissions,
/// establish passkey enrollment, or link identities.
enum AccountSignInProvider {
    case email, google, microsoftWork, apple, other

    init(subject: String) {
        let parts = subject.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[1].isEmpty else { self = .other; return }
        switch parts[0] {
        case "auth0": self = .email
        case "google-oauth2": self = .google
        case "waad": self = .microsoftWork
        case "apple": self = .apple
        default: self = .other
        }
    }
}

/// Explicit connections keep each button on its intended Universal Login route.
enum AccountSignInFlow {
    case google, microsoftWork, email, signUp

    static let microsoftWorkConnection = "notchscape-microsoft-work"

    var connection: String {
        switch self {
        case .google: "google-oauth2"
        case .microsoftWork: Self.microsoftWorkConnection
        case .email, .signUp: "Username-Password-Authentication"
        }
    }

    var parameters: [String: String] {
        switch self {
        case .google, .email: [:]
        case .microsoftWork: ["prompt": "select_account"]
        case .signUp: ["screen_hint": "signup", "prompt": "login"]
        }
    }

    func matchesProvider(of subject: String) -> Bool {
        let expected: AccountSignInProvider = switch self {
        case .google: .google
        case .microsoftWork: .microsoftWork
        case .email, .signUp: .email
        }
        return AccountSignInProvider(subject: subject) == expected
    }
}

enum AccountSignInError: LocalizedError {
    case cancelled, timedOut, alreadyStarted, unexpectedProvider

    var errorDescription: String? {
        switch self {
        case .cancelled: "Sign-in was canceled. Your local settings are unchanged."
        case .timedOut: "The sign-in window expired. Please try again; your local settings are unchanged."
        case .alreadyStarted: "A sign-in attempt is already in progress."
        case .unexpectedProvider: "The browser returned a different sign-in method. Choose your intended sign-in option and try again."
        }
    }
}

/// A bounded, one-shot bridge around the SDK callback. In particular, a browser
/// that disappears without a callback cannot leave onboarding disabled forever.
/// A late callback after cancellation must never store credentials.
@MainActor final class AccountSignInAttempt<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, any Error>?
    private var timeoutTask: Task<Void, Never>?
    private var started = false
    private let cancelBrowser: @MainActor () -> Void

    init(cancelBrowser: @escaping @MainActor () -> Void) {
        self.cancelBrowser = cancelBrowser
    }

    func run(timeout: Duration = .seconds(600),
             start: (@escaping @MainActor @Sendable (Result<Value, any Error>) -> Void) -> Void) async throws -> Value {
        guard !started else { throw AccountSignInError.alreadyStarted }
        started = true
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                timeoutTask = Task { [weak self] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    self?.cancel(reason: .timedOut)
                }
                start { [weak self] result in _ = self?.finish(result) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
    }

    func cancel(reason: AccountSignInError = .cancelled) {
        guard finish(.failure(reason)) else { return }
        cancelBrowser()
    }

    @discardableResult
    private func finish(_ result: Result<Value, any Error>) -> Bool {
        guard let continuation else { return false }
        self.continuation = nil
        timeoutTask?.cancel(); timeoutTask = nil
        continuation.resume(with: result)
        return true
    }
}
