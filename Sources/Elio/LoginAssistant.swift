import SwiftUI
import WebKit

// Offers saved logins when a sign-in form gets focus, and offers to save the one just typed.
// The script runs in its own JavaScript world: pages can neither see it nor talk to Elio through it,
// and logins only ever go to the frame whose origin they were saved for.
@MainActor
@Observable
final class LoginAssistant: NSObject, WKScriptMessageHandler {
    static let shared = LoginAssistant()
    static let world = WKContentWorld.world(name: "elio-logins")

    struct Offer {
        let host: String
        let logins: [PasswordVault.Login]
        weak var webView: WKWebView?
        let frame: WKFrameInfo
    }

    struct SaveOffer: Equatable {
        let host: String
        let account: String
        let password: String
    }

    var offer: Offer?
    var saveOffer: SaveOffer?

    // Private pages fill saved logins but never offer to save new ones.
    @ObservationIgnored private let readOnly = NSHashTable<WKUserContentController>.weakObjects()

    func install(in controller: WKUserContentController, saving: Bool = true) {
        if !saving { readOnly.add(controller) }
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: Self.world))
        controller.add(self, contentWorld: Self.world, name: "elioLogin")
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { handle(message) }
    }

    private func handle(_ message: WKScriptMessage) {
        let host = message.frameInfo.securityOrigin.host
        guard !host.isEmpty, let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "focus":
            let logins = PasswordVault.logins(for: host)
            guard !logins.isEmpty else { return }
            withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                offer = Offer(host: host, logins: logins, webView: message.webView, frame: message.frameInfo)
            }
        case "submit":
            if let controller = message.webView?.configuration.userContentController, readOnly.contains(controller) { return }
            let account = body["username"] as? String ?? ""
            guard let password = body["password"] as? String, !password.isEmpty else { return }
            let known = PasswordVault.logins(for: host).first { $0.account == account }
            if let known, PasswordVault.password(for: known) == password { return }
            withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                offer = nil
                saveOffer = SaveOffer(host: host, account: account, password: password)
            }
        default:
            break
        }
    }

    func fill(with login: PasswordVault.Login) {
        guard let offer, let webView = offer.webView, let password = PasswordVault.password(for: login) else { return }
        webView.callAsyncJavaScript("window.__elioFill(user, pass)", arguments: ["user": login.account, "pass": password],
                                    in: offer.frame, in: Self.world) { _ in }
        withAnimation(.easeOut(duration: 0.2)) { self.offer = nil }
    }

    func saveOffered() {
        guard let saveOffer else { return }
        PasswordVault.save(server: saveOffer.host, account: saveOffer.account, password: saveOffer.password)
        withAnimation(.easeOut(duration: 0.2)) { self.saveOffer = nil }
    }

    func dismiss() {
        withAnimation(.easeOut(duration: 0.2)) {
            offer = nil
            saveOffer = nil
        }
    }

    private static let script = """
    (() => {
      if (window.__elioLoginsReady) return;
      window.__elioLoginsReady = true;
      const post = (body) => webkit.messageHandlers.elioLogin.postMessage(body);
      const visible = (el) => !!el && el.offsetParent !== null && !el.disabled;
      const passwords = (root) => [...root.querySelectorAll('input[type=password]')].filter(visible);
      const userField = (root, password) => {
        const inputs = [...root.querySelectorAll('input')].filter((i) => visible(i) && ['text', 'email', 'tel', ''].includes(i.type));
        const before = password ? inputs.filter((i) => i.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING) : inputs;
        const named = before.filter((i) => /user|mail|login|identifiant|account|name/i.test(i.name + i.id + i.autocomplete));
        return named.at(-1) || before.at(-1) || inputs[0];
      };
      const isLoginField = (el) => el instanceof HTMLInputElement &&
        (el.type === 'password' || (passwords(el.form || document).length > 0 && el === userField(el.form || document, passwords(el.form || document)[0])) ||
         el.autocomplete === 'username' || el.autocomplete === 'email');
      document.addEventListener('focusin', (e) => { if (isLoginField(e.target)) post({ type: 'focus' }); }, true);

      const set = (el, value) => {
        if (!el) return;
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, value);
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      };
      window.__elioFill = (user, pass) => {
        const password = passwords(document)[0];
        const root = password?.form || document;
        set(userField(root, password), user);
        set(password, pass);
      };

      const capture = (root) => {
        const password = passwords(root || document).find((p) => p.value);
        if (!password) return;
        const user = userField(password.form || document, password);
        post({ type: 'submit', username: user?.value || '', password: password.value });
      };
      document.addEventListener('submit', (e) => capture(e.target), true);
      document.addEventListener('click', (e) => {
        const button = e.target.closest?.('button, input[type=submit]');
        if (button) capture(button.form || button.closest('form'));
      }, true);
      document.addEventListener('keydown', (e) => {
        if (e.key === 'Enter' && e.target instanceof HTMLInputElement && e.target.type === 'password') capture(e.target.form);
      }, true);
    })();
    """
}

struct LoginOfferPill: View {
    let assistant: LoginAssistant

    var body: some View {
        Group {
            if let offer = assistant.offer {
                HStack(spacing: 10) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.secondary)
                    if offer.logins.count == 1, let login = offer.logins.first {
                        Button { assistant.fill(with: login) } label: {
                            HStack(spacing: 6) {
                                Text("Se connecter en tant que").foregroundStyle(.secondary)
                                Text(login.account.isEmpty ? offer.host : login.account).fontWeight(.semibold)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Menu {
                            ForEach(offer.logins) { login in
                                Button(login.account.isEmpty ? login.server : login.account) { assistant.fill(with: login) }
                            }
                        } label: {
                            Text("Se connecter sur \(offer.host)").fontWeight(.semibold)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .fixedSize()
                    }
                    closeButton
                }
            } else if let save = assistant.saveOffer {
                HStack(spacing: 10) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.secondary)
                    Text("Enregistrer le mot de passe pour \(save.host) ?")
                    Button("Enregistrer") { assistant.saveOffered() }
                        .buttonStyle(.plain)
                        .fontWeight(.semibold)
                    closeButton
                }
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 14)
        .frame(height: 34)
        .glassEffect(.regular, in: .capsule)
    }

    private var closeButton: some View {
        Button { assistant.dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
        .help("Pas maintenant")
    }
}
