import Foundation

@main struct AccountSignInAttemptTests {
    @MainActor static func main() async throws {
        precondition(AccountSignInProvider(subject: "auth0|alice") == .email)
        precondition(AccountSignInProvider(subject: "google-oauth2|alice") == .google)
        precondition(AccountSignInProvider(subject: "waad|alice") == .microsoftWork)
        precondition(AccountSignInProvider(subject: "waad|notchscape-microsoft-work|alice") == .microsoftWork)
        precondition(AccountSignInProvider(subject: "apple|alice") == .apple)
        for unknown in ["", "auth0|", "auth0", "google-oauth2|", "google-oauth2-fake|alice", "waad|", "windowslive|alice", "AUTH0|alice", "other|alice"] {
            precondition(AccountSignInProvider(subject: unknown) == .other)
        }
        precondition(AccountSignInFlow.google.connection == "google-oauth2")
        precondition(AccountSignInFlow.microsoftWork.connection == "notchscape-microsoft-work")
        precondition(AccountSignInFlow.microsoftWork.parameters == ["prompt": "select_account"])
        precondition(AccountSignInFlow.microsoftWork.matchesProvider(of: "waad|alice"))
        for subject in ["windowslive|alice", "google-oauth2|alice", "auth0|alice", "waad|"] {
            precondition(!AccountSignInFlow.microsoftWork.matchesProvider(of: subject))
        }
        precondition(AccountSignInFlow.email.connection == "Username-Password-Authentication")
        precondition(AccountSignInFlow.signUp.connection == AccountSignInFlow.email.connection)
        precondition(AccountSignInFlow.google.parameters.isEmpty)
        precondition(AccountSignInFlow.email.parameters.isEmpty)
        precondition(AccountSignInFlow.signUp.parameters == ["screen_hint": "signup", "prompt": "login"])
        for flow in [AccountSignInFlow.email, .signUp] {
            precondition(flow.matchesProvider(of: "auth0|alice"))
            precondition(!flow.matchesProvider(of: "google-oauth2|alice"))
        }
        precondition(AccountSignInFlow.google.matchesProvider(of: "google-oauth2|alice"))
        precondition(!AccountSignInFlow.google.matchesProvider(of: "auth0|alice"))
        for flow in [AccountSignInFlow.google, .email, .signUp] {
            for subject in ["", "apple|alice", "auth0|", "google-oauth2-fake|alice", "waad|alice"] {
                precondition(!flow.matchesProvider(of: subject))
            }
        }
        var cancellations = 0
        let success = AccountSignInAttempt<String> { cancellations += 1 }
        let result = try await success.run { callback in
            callback(.success("synthetic"))
            callback(.failure(AccountSignInError.cancelled)) // Duplicate callback is ignored.
        }
        precondition(result == "synthetic" && cancellations == 0)
        success.cancel()
        precondition(cancellations == 0)

        let cancelled = AccountSignInAttempt<String> { cancellations += 1 }
        do {
            _ = try await cancelled.run { callback in
                cancelled.cancel()
                callback(.success("late synthetic result"))
            }
            preconditionFailure("Cancellation must win over a late success")
        } catch AccountSignInError.cancelled { }
        precondition(cancellations == 1)
        cancelled.cancel()
        precondition(cancellations == 1)

        let timeout = AccountSignInAttempt<String> { cancellations += 1 }
        do {
            _ = try await timeout.run(timeout: .milliseconds(10)) { _ in }
            preconditionFailure("Missing browser callback must time out")
        } catch AccountSignInError.timedOut { }
        precondition(cancellations == 2)

        let taskAttempt = AccountSignInAttempt<String> { cancellations += 1 }
        let task = Task { @MainActor in try await taskAttempt.run { _ in } }
        await Task.yield()
        task.cancel()
        do { _ = try await task.value; preconditionFailure("Cancelled task must not succeed") }
        catch is CancellationError { }
        catch AccountSignInError.cancelled { }
        print("Passed sign-in checks: Google, email and Microsoft work routing, provider matching, success, duplicate and late callbacks, cancellation and timeout")
    }
}
