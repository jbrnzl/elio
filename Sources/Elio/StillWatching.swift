import WebKit

// TF1's player stops after a while to ask whether someone is still there: Elio answers by pressing « Reprendre ».
@MainActor
enum StillWatching {
    static let world = WKContentWorld.world(name: "elio-still-watching")

    static func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
    }

    static let script = """
    (() => {
      const host = location.hostname;
      if (host !== 'tf1.fr' && !host.endsWith('.tf1.fr')) return;
      const asks = /toujours l[àa]\\s*\\?/i;
      const resume = () => {
        for (const button of document.querySelectorAll('button, [role=button]')) {
          if (!/^\\s*reprendre\\s*$/i.test(button.textContent)) continue;
          for (let box = button.parentElement, i = 0; box && box !== document.body && i < 6; box = box.parentElement, i++) {
            if (asks.test(box.textContent)) { button.click(); return; }
          }
        }
      };
      let pending = null;
      new MutationObserver(() => { pending ??= setTimeout(() => { pending = null; resume(); }, 500); })
        .observe(document, { childList: true, subtree: true, characterData: true });
    })();
    """
}
