import AppKit
import SwiftUI
import UserNotifications
import WebKit

@MainActor
protocol NotificationPoster: AnyObject {
    func authorize() async -> Bool
    func post(id: String, title: String, subtitle: String, body: String, silent: Bool, info: [String: String])
    func remove(id: String)
}

// WebKit gives apps no way to receive a page's notifications, so Elio replaces window.Notification and posts them itself.
// Only pages that are open can notify: there is no web push.
@MainActor
@Observable
final class WebNotifications: NSObject, WKScriptMessageHandlerWithReply {
    enum Decision: String, Codable { case granted, denied }

    private(set) var decisions: [String: Decision] = [:]
    @ObservationIgnored weak var poster: NotificationPoster?
    @ObservationIgnored var ask: (_ host: String, _ webView: WKWebView) async -> Bool? = WebNotifications.prompt
    @ObservationIgnored var filID: (WKWebView) -> UUID? = { _ in nil }
    @ObservationIgnored var open: (UUID) -> Void = { _ in }
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let controllers = NSHashTable<WKUserContentController>.weakObjects()
    @ObservationIgnored private let pages = NSMapTable<NSString, WKWebView>.strongToWeakObjects()
    @ObservationIgnored private var asking: [String: Task<Bool?, Never>] = [:]
    @ObservationIgnored private var authorized: Bool?

    init(file: URL) {
        self.file = file
        super.init()
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([String: Decision].self, from: data) {
            decisions = saved
        }
    }

    func install(in controller: WKUserContentController) {
        controllers.add(controller)
        controller.addScriptMessageHandler(self, contentWorld: .page, name: "elioNotify")
        controller.addUserScript(script)
    }

    func forget(_ origin: String) {
        decisions[origin] = nil
        decided()
    }

    func clicked(fil: String?, page: String?) {
        NSApp?.activate()
        if let fil = fil.flatMap(UUID.init(uuidString:)) { open(fil) }
        guard let page, UUID(uuidString: page) != nil, let webView = pages.object(forKey: page as NSString) else { return }
        webView.evaluateJavaScript("window.__elioNotificationClick?.('\(page)')", in: nil, in: .page)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String,
              let origin = Self.origin(of: message.frameInfo.securityOrigin), let webView = message.webView else { return (nil, nil) }
        switch type {
        case "request":
            return (await request(origin, from: webView), nil)
        case "show":
            return (await show(body, from: origin, in: webView), nil)
        case "close":
            if let id = body["id"] as? String { poster?.remove(id: postID(body, origin: origin) ?? id) }
            return (nil, nil)
        default:
            return (nil, nil)
        }
    }

    private func request(_ origin: String, from webView: WKWebView) async -> String {
        if let decision = decisions[origin] { return decision.rawValue }
        let task = asking[origin] ?? Task { await ask(URL(string: origin)?.host() ?? origin, webView) }
        asking[origin] = task
        let answer = await task.value
        asking[origin] = nil
        guard let answer else { return decisions[origin]?.rawValue ?? "default" }
        if decisions[origin] == nil {
            decisions[origin] = answer ? .granted : .denied
            decided()
        }
        if answer, authorized == nil { authorized = await poster?.authorize() }
        return decisions[origin]?.rawValue ?? "default"
    }

    private func show(_ body: [String: Any], from origin: String, in webView: WKWebView) async -> Bool {
        guard decisions[origin] == .granted, let poster, let page = body["id"] as? String, UUID(uuidString: page) != nil else { return false }
        if authorized == nil { authorized = await poster.authorize() }
        guard authorized == true else { return false }
        pages.setObject(webView, forKey: page as NSString)
        var info = ["page": page]
        if let fil = filID(webView) { info["fil"] = fil.uuidString }
        poster.post(id: postID(body, origin: origin) ?? page, title: body["title"] as? String ?? "",
                    subtitle: URL(string: origin)?.host() ?? origin, body: body["body"] as? String ?? "",
                    silent: body["silent"] as? Bool ?? false, info: info)
        return true
    }

    // A tag replaces the site's earlier notification with the same tag, as in browsers.
    private func postID(_ body: [String: Any], origin: String) -> String? {
        (body["tag"] as? String).flatMap { $0.isEmpty ? nil : "\(origin)#\($0)" }
    }

    private func decided() {
        if let data = try? JSONEncoder().encode(decisions) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        let fresh = script
        for controller in controllers.allObjects {
            let others = controller.userScripts.filter { !$0.source.hasPrefix(Self.marker) }
            controller.removeAllUserScripts()
            (others + [fresh]).forEach(controller.addUserScript)
        }
    }

    private var script: WKUserScript {
        let map = decisions.mapValues(\.rawValue)
        let json = (try? JSONSerialization.data(withJSONObject: map)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return WKUserScript(source: Self.marker + Self.shim.replacingOccurrences(of: "__DECISIONS__", with: json),
                            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }

    static func origin(of origin: WKSecurityOrigin) -> String? {
        guard ["https", "http"].contains(origin.protocol), !origin.host.isEmpty else { return nil }
        return "\(origin.protocol)://\(origin.host)" + (origin.port == 0 ? "" : ":\(origin.port)")
    }

    private static func prompt(host: String, webView: WKWebView) async -> Bool? {
        guard let window = webView.window else { return nil }
        let alert = NSAlert()
        alert.messageText = "\(host) veut t’envoyer des notifications"
        alert.informativeText = "Elio les affichera dans le Centre de notifications tant que la page est ouverte. Tu peux changer d’avis dans Réglages › Notifications."
        alert.addButton(withTitle: "Autoriser")
        alert.addButton(withTitle: "Refuser")
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    private static let marker = "/* elio-notifications */"

    private static let shim = #"""
    (() => {
      const handler = window.webkit?.messageHandlers?.elioNotify;
      if (!window.isSecureContext || !handler) return;
      const decisions = __DECISIONS__;
      let permission = decisions[location.origin] || 'default';
      const shown = new Map();
      const fire = (n, type) => {
        const event = new Event(type, { cancelable: type === 'click' });
        n['on' + type]?.call(n, event);
        n.dispatchEvent(event);
        return event;
      };
      class Notification extends EventTarget {
        static get permission() { return permission; }
        static get maxActions() { return 0; }
        static async requestPermission(callback) {
          if (permission === 'default' && navigator.userActivation?.isActive !== false)
            permission = await handler.postMessage({ type: 'request' }) || permission;
          callback?.(permission);
          return permission;
        }
        #id = crypto.randomUUID();
        constructor(title, options = {}) {
          super();
          if (arguments.length === 0) throw new TypeError("Notification needs a title");
          Object.assign(this, { title: String(title), body: String(options.body ?? ''), tag: String(options.tag ?? ''),
            icon: String(options.icon ?? ''), data: options.data ?? null, silent: !!options.silent, dir: options.dir ?? 'auto',
            lang: options.lang ?? '', onclick: null, onshow: null, onerror: null, onclose: null });
          shown.set(this.#id, this);
          handler.postMessage({ type: 'show', id: this.#id, title: this.title, body: this.body, tag: this.tag, silent: this.silent })
            .then(ok => fire(this, ok ? 'show' : 'error'), () => fire(this, 'error'));
        }
        close() {
          if (!shown.delete(this.#id)) return;
          handler.postMessage({ type: 'close', id: this.#id, tag: this.tag });
          fire(this, 'close');
        }
      }
      Object.defineProperty(window, 'Notification', { value: Notification, writable: true, configurable: true });
      Object.defineProperty(window, '__elioNotificationClick', { value: id => {
        const n = shown.get(id);
        if (n && !fire(n, 'click').defaultPrevented) window.focus();
      } });
      const query = navigator.permissions?.query?.bind(navigator.permissions);
      if (query) navigator.permissions.query = descriptor => descriptor?.name !== 'notifications' ? query(descriptor)
        : Promise.resolve(Object.assign(new EventTarget(), { name: 'notifications', onchange: null,
            state: permission === 'default' ? 'prompt' : permission }));
    })();
    """#
}

// Created only inside the .app bundle: UNUserNotificationCenter needs one, and tests never touch it.
@MainActor
final class SystemNotifications: NSObject, NotificationPoster, UNUserNotificationCenterDelegate {
    static var isAvailable: Bool { Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil }

    var onClick: ((_ fil: String?, _ page: String?) -> Void)? {
        didSet { pending.forEach { onClick?($0.0, $0.1) }; pending = [] }
    }
    private var pending: [(String?, String?)] = []

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func authorize() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(id: String, title: String, subtitle: String, body: String, silent: Bool, info: [String: String]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.threadIdentifier = subtitle
        content.userInfo = info
        if !silent { content.sound = .default }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func remove(id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let fil = info["fil"] as? String, page = info["page"] as? String
        await MainActor.run {
            if let onClick { onClick(fil, page) } else { pending.append((fil, page)) }
        }
    }
}

struct NotificationSettings: View {
    @Environment(Store.self) private var store

    var body: some View {
        let sites = store.notifications.decisions.sorted { $0.key < $1.key }
        VStack(alignment: .leading, spacing: 10) {
            Text("Les sites autorisés affichent leurs notifications dans le Centre de notifications, tant que leur page est ouverte dans Elio. Oublier un site lui permet de redemander.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if sites.isEmpty {
                Text("Aucun site n’a encore demandé à t’envoyer des notifications.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 8)
            } else {
                List(sites, id: \.key) { site in
                    let host = URL(string: site.key)?.host() ?? site.key
                    HStack(spacing: 10) {
                        FaviconView(url: URL(string: site.key), title: host, size: 16)
                        Text(host).lineLimit(1)
                        Spacer()
                        Text(site.value == .granted ? "Autorisé" : "Refusé")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) { store.notifications.forget(site.key) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Oublier ce site")
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
        .padding(16)
        .frame(width: 520, height: 420)
    }
}
