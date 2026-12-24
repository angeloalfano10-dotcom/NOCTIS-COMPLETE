import AuthenticationServices
import CryptoKit
import FirebaseAuth
import FirebaseCore
import Foundation
import GoogleSignIn
import NoctisCore
import UIKit

/// Sign-in through Firebase: Google, Apple (when the build has it), and email with a password. The account only tells
/// NOCTIS who the owner is; settings stay on the phone and with NOCTIS.
///
/// Without a `GoogleService-Info.plist` in the app, nothing here touches Firebase and every sign-in says so in words.
@MainActor
final class FirebaseAccountService: AccountService {
    let isConfigured: Bool
    private let appleEnabled: Bool
    private let apple = AppleAuthorizer()
    /// The code Apple gave at the last sign-in: it is needed to revoke the owner's Apple sign-in when they delete the account.
    private var appleCode: AppleCode?

    /// Apple's code works once, and only for five minutes, so it is kept with the time it came and what it was asked for.
    private struct AppleCode {
        let value: String
        let at = Date()
        /// Asked for on the "Confirm it's you" sheet, and not left over from signing in.
        let confirmed: Bool

        var isFresh: Bool { abs(at.timeIntervalSinceNow) < 4 * 60 }
    }

    init(appleEnabled: Bool) {
        self.appleEnabled = appleEnabled
        if Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil {
            if FirebaseApp.app() == nil { FirebaseApp.configure() }
            isConfigured = FirebaseApp.app() != nil
        } else {
            isConfigured = false
        }
    }

    var current: Person? {
        guard isConfigured, let user = Auth.auth().currentUser else { return nil }
        return Self.person(user)
    }

    // MARK: Signing in

    func signInWithGoogle() async throws -> Person {
        guard isConfigured else { throw AccountError.notConfigured }
        do {
            let credential = try await googleCredential()
            let result = try await Auth.auth().signIn(with: credential)
            return Self.person(result.user)
        } catch {
            throw Self.map(error)
        }
    }

    func signInWithApple() async throws -> Person {
        guard isConfigured else { throw AccountError.notConfigured }
        guard appleEnabled else { throw AccountError.notAvailableHere }
        do {
            let outcome = try await apple.authorize()
            appleCode = outcome.authorizationCode.map { AppleCode(value: $0, confirmed: false) }
            let result = try await Auth.auth().signIn(with: outcome.credential)
            // Apple gives the name once, at the first sign-in: keep it.
            if (result.user.displayName ?? "").isEmpty, let name = outcome.fullName {
                let formatted = PersonNameComponentsFormatter.localizedString(from: name, style: .default)
                if !formatted.isEmpty {
                    let change = result.user.createProfileChangeRequest()
                    change.displayName = formatted
                    try? await change.commitChanges()
                }
            }
            return Self.person(result.user)
        } catch {
            throw Self.map(error)
        }
    }

    func signIn(email: String, password: String) async throws -> Person {
        guard isConfigured else { throw AccountError.notConfigured }
        do {
            let result = try await Auth.auth().signIn(withEmail: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            return Self.person(result.user)
        } catch {
            throw Self.map(error)
        }
    }

    func createAccount(name: String, email: String, password: String) async throws -> Person {
        guard isConfigured else { throw AccountError.notConfigured }
        do {
            let result = try await Auth.auth().createUser(withEmail: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            let change = result.user.createProfileChangeRequest()
            change.displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            try? await change.commitChanges()
            try? await result.user.sendEmailVerification()
            return Self.person(result.user)
        } catch {
            throw Self.map(error)
        }
    }

    func sendPasswordReset(email: String) async throws {
        guard isConfigured else { throw AccountError.notConfigured }
        do {
            try await Auth.auth().sendPasswordReset(withEmail: email.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            throw Self.map(error)
        }
    }

    func sendVerification() async throws {
        guard isConfigured, let user = Auth.auth().currentUser else { throw AccountError.notConfigured }
        do { try await user.sendEmailVerification() } catch { throw Self.map(error) }
    }

    func reload() async -> Person? {
        guard isConfigured, let user = Auth.auth().currentUser else { return nil }
        try? await user.reload()
        return Auth.auth().currentUser.map(Self.person)
    }

    func rename(_ name: String) async throws {
        guard isConfigured, let user = Auth.auth().currentUser else { throw AccountError.notConfigured }
        do {
            let change = user.createProfileChangeRequest()
            change.displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            try await change.commitChanges()
        } catch {
            throw Self.map(error)
        }
    }

    func signOut() async {
        guard isConfigured else { return }
        try? Auth.auth().signOut()
        GIDSignIn.sharedInstance.signOut()
        appleCode = nil
    }

    // MARK: Confirming it's you, and deleting

    func reauthenticate(_ method: ReauthMethod) async throws {
        guard isConfigured, let user = Auth.auth().currentUser else { throw AccountError.notConfigured }
        do {
            switch method {
            case .password(let password):
                guard let email = user.email else { throw AccountError.failed("") }
                _ = try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: password))
            case .google:
                _ = try await user.reauthenticate(with: try await googleCredential())
            case .apple:
                guard appleEnabled else { throw AccountError.notAvailableHere }
                let outcome = try await apple.authorize()
                guard let code = outcome.authorizationCode else { throw AccountError.failed("Apple didn’t send what NOCTIS needs. Try again.") }
                _ = try await user.reauthenticate(with: outcome.credential)
                appleCode = AppleCode(value: code, confirmed: true)
            }
        } catch {
            throw Self.map(error)
        }
    }

    func deleteAccount() async throws {
        guard isConfigured, let user = Auth.auth().currentUser else { throw AccountError.notConfigured }
        do {
            if user.providerData.contains(where: { $0.providerID == "apple.com" }) {
                try await revokeApple()
            }
            try await user.delete()
            GIDSignIn.sharedInstance.signOut()
        } catch {
            throw Self.map(error)
        }
    }

    /// Apple asks apps to revoke the sign-in when an account is deleted, which needs a fresh code from Apple. Without one, or
    /// when Apple turns it down, the owner confirms with Apple once more and it is tried with the new code.
    private func revokeApple() async throws {
        let code = appleCode
        appleCode = nil                                         // it works once, whatever comes of it
        guard let code, code.isFresh else { throw AccountError.needsRecentSignIn }
        do {
            try await Auth.auth().revokeToken(withAuthorizationCode: code.value)
        } catch {
            if Self.map(error) == .offline { throw AccountError.offline }
            // Turned down even with a code asked for a moment ago: asking again would only go round in circles.
            guard !code.confirmed else {
                throw AccountError.failed("Apple couldn’t end your sign-in, so nothing was deleted. Try again, or write to hello@offhours.tech.")
            }
            throw AccountError.needsRecentSignIn
        }
    }

    // MARK: Google

    private func googleCredential() async throws -> AuthCredential {
        guard let clientID = FirebaseApp.app()?.options.clientID, Self.hasURLScheme(Self.reversed(clientID)) else {
            throw AccountError.notConfigured
        }
        guard let presenter = Presenter.top else { throw AccountError.failed("") }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        guard let idToken = result.user.idToken?.tokenString else {
            throw AccountError.failed("Google didn’t send what NOCTIS needs. Try again.")
        }
        return GoogleAuthProvider.credential(withIDToken: idToken, accessToken: result.user.accessToken.tokenString)
    }

    /// "123-abc.apps.googleusercontent.com" becomes "com.googleusercontent.apps.123-abc": the address Google sends the owner back to.
    private static func reversed(_ clientID: String) -> String {
        clientID.split(separator: ".").reversed().joined(separator: ".")
    }

    /// Google's sign-in crashes the app if its return address isn't registered, so it is checked first.
    private static func hasURLScheme(_ scheme: String) -> Bool {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        return types.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains(scheme) == true }
    }

    // MARK: Reading Firebase

    private static func person(_ user: User) -> Person {
        let ids = user.providerData.map(\.providerID)
        // Apple first: deleting an account that has it needs a fresh confirmation from Apple, whatever else is on it.
        let provider: Person.Provider = ids.contains("apple.com") ? .apple : (ids.contains("google.com") ? .google : .password)
        return Person(uid: user.uid, name: user.displayName ?? "", email: user.email ?? "", verified: user.isEmailVerified, provider: provider)
    }

    /// Firebase, Google and Apple each report problems their own way. Here they become the app's few, calm ones.
    private static func map(_ error: Error) -> AccountError {
        if let e = error as? AccountError { return e }
        let ns = error as NSError
        switch ns.domain {
        case "FIRAuthErrorDomain":
            switch ns.code {
            case 17007: return .emailInUse
            case 17008, 17034: return .invalidEmail
            case 17009, 17004: return .wrongCredentials
            case 17010: return .tooManyAttempts
            case 17011: return .noSuchAccount
            case 17014: return .needsRecentSignIn
            case 17020: return .offline
            case 17026: return .weakPassword
            case 17005: return .disabled
            case 17006: return .notAvailableHere
            case 17058: return .cancelled
            case 17012, 17025: return .failed("That email is already used with another way of signing in. Try email or Google instead.")
            default: return .failed("")
            }
        case "com.google.GIDSignIn":
            return ns.code == -5 ? .cancelled : .failed("Google sign-in didn’t finish. Try again.")
        case "com.apple.AuthenticationServices.AuthorizationError":
            return ns.code == 1001 ? .cancelled : .failed("Apple sign-in didn’t finish. Try again.")
        case NSURLErrorDomain:
            return .offline
        default:
            return .failed("")
        }
    }
}

// MARK: - Apple

/// Runs Sign in with Apple and hands back what Firebase needs: a credential made with a one-time value, the authorization
/// code (kept to revoke the sign-in later) and the name Apple shares on the first sign-in.
@MainActor
final class AppleAuthorizer: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    struct Outcome {
        let credential: AuthCredential
        let authorizationCode: String?
        let fullName: PersonNameComponents?
    }

    private var continuation: CheckedContinuation<Outcome, Error>?
    private var controller: ASAuthorizationController?
    private var rawNonce = ""

    func authorize() async throws -> Outcome {
        guard continuation == nil else { throw AccountError.cancelled }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw AccountError.failed("") }
        rawNonce = bytes.map { String(format: "%02x", $0) }.joined()
        let digest = SHA256.hash(data: Data(rawNonce.utf8)).map { String(format: "%02x", $0) }.joined()

        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = digest
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        defer { finish() }
        guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = apple.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
            continuation?.resume(throwing: AccountError.failed("Apple didn’t send what NOCTIS needs. Try again."))
            return
        }
        let credential = OAuthProvider.appleCredential(withIDToken: token, rawNonce: rawNonce, fullName: apple.fullName)
        let code = apple.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        continuation?.resume(returning: Outcome(credential: credential, authorizationCode: code, fullName: apple.fullName))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        defer { finish() }
        continuation?.resume(throwing: error)
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        if let window = Presenter.top?.view.window { return window }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
            if let key = active.windows.first(where: \.isKeyWindow) { return key }
            return ASPresentationAnchor(windowScene: active)
        }
        if let anyScene = scenes.first {
            if let key = anyScene.windows.first(where: \.isKeyWindow) { return key }
            return ASPresentationAnchor(windowScene: anyScene)
        }
        return ASPresentationAnchor()
    }

    private func finish() {
        continuation = nil
        controller = nil
        rawNonce = ""
    }
}
