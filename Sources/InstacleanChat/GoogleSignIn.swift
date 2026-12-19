import AppKit
import CryptoKit
import Foundation
import Security

enum GoogleIDToken {
    static func email(from idToken: String) -> String? {
        let parts = idToken.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
        payload = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = payload.count % 4
        if remainder > 0 { payload += String(repeating: "=", count: 4 - remainder) }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let email = json["email"] as? String,
              !email.isEmpty else { return nil }
        return email
    }
}

enum GoogleSignInError: LocalizedError {
    case cancelled
    case failed

    var errorDescription: String? {
        switch self {
        case .cancelled: return nil
        case .failed: return "Google sign-in didn’t complete. Try again."
        }
    }
}

@MainActor
final class GoogleSignIn: NSObject {
    static let shared = GoogleSignIn()

    /// Instaclean's iOS Google client. It is a public client, so the browser can return here without a secret.
    private let clientID = "1030825536346-k0g7noqhor19e2tlstds2ljnp9tbfugh.apps.googleusercontent.com"
    private let callbackScheme = "com.googleusercontent.apps.1030825536346-k0g7noqhor19e2tlstds2ljnp9tbfugh"
    private var redirectURI: String { "\(callbackScheme):/oauth2redirect" }
    private var pending: Pending?

    private override init() {
        super.init()
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(_:reply:)),
            forEventClass: AEEventClass(0x4755524C),
            andEventID: AEEventID(0x4755524C)
        )
    }

    func idToken() async throws -> String {
        cancel()
        let state = UUID().uuidString
        let verifier = Self.randomVerifier()
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "response_mode", value: "query"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "nonce", value: UUID().uuidString),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "select_account")
        ]
        guard let url = components.url else { throw GoogleSignInError.failed }
        await leaveFullScreen()

        return try await withCheckedThrowingContinuation { continuation in
            pending = Pending(state: state, verifier: verifier, continuation: continuation)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open(url, configuration: configuration) { application, error in
                Task { @MainActor in
                    guard error == nil else {
                        if let pending = self.pending {
                            self.pending = nil
                            pending.continuation.resume(throwing: GoogleSignInError.failed)
                        }
                        return
                    }
                    application?.activate(options: [.activateAllWindows])
                }
            }
        }
    }

    /// A fullscreen chat window lives on its own desktop, so the browser opens where the user cannot see it.
    private func leaveFullScreen() async {
        guard let window = NSApp.mainWindow ?? NSApp.keyWindow,
              window.styleMask.contains(.fullScreen) else { return }
        window.toggleFullScreen(nil)
        try? await Task.sleep(for: .milliseconds(900))
    }

    func cancel() {
        let waiting = pending
        pending = nil
        waiting?.continuation.resume(throwing: GoogleSignInError.cancelled)
    }

    func handle(_ url: URL) {
        guard url.scheme == callbackScheme, let pending else { return }
        self.pending = nil
        let state = pending.state
        let verifier = pending.verifier
        let continuation = pending.continuation
        Task {
            do {
                let token = try await Self.exchange(url: url, expectedState: state, verifier: verifier, clientID: clientID, redirectURI: redirectURI)
                continuation.resume(returning: token)
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    @objc private func handleGetURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(0x2D2D2D2D))?.stringValue,
              let url = URL(string: text) else { return }
        handle(url)
    }

    private static func exchange(url: URL, expectedState: String, verifier: String, clientID: String, redirectURI: String) async throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let values = Dictionary(uniqueKeysWithValues: items.compactMap { item in
            item.value.map { (item.name, $0) }
        })
        guard values["error"] == nil, values["state"] == expectedState, let code = values["code"], !code.isEmpty else {
            throw GoogleSignInError.failed
        }

        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code_verifier", value: verifier)
        ]
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["id_token"] as? String, !token.isEmpty else {
            throw GoogleSignInError.failed
        }
        return token
    }

    private static func randomVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncoded()
    }

    private static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded()
    }

    private struct Pending {
        let state: String
        let verifier: String
        let continuation: CheckedContinuation<String, Error>
    }
}

private extension Data {
    func base64URLEncoded() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
