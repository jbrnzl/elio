import Foundation
import WebKit

// What YouTube answered, written to a file: its wall often shows on one account only, where Elio cannot go and look.
// A wall that stays is always written to `wallLog`; started with ELIO_YOUTUBE_TRACE=<file>, Elio writes every answer there.
final class YouTubeTrace: NSObject, WKScriptMessageHandler {
    static let name = "elioYouTube"
    static let wallName = "elioYouTubeWall"
    static let wallLog = URL.libraryDirectory.appending(path: "Logs/\(AppFolder.url.lastPathComponent)/youtube-wall.log").path
    // Elio's own world hears the page's script there: the page cannot see who listens.
    static let world = WKContentWorld.world(name: "elio-youtube")
    static let wallScript = "document.addEventListener('elio-youtube-wall', (event) => webkit.messageHandlers.elioYouTubeWall.postMessage(String(event.detail)));"
    let file: String

    init(file: String) { self.file = file }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.securityOrigin.host.hasSuffix("youtube.com"), let line = message.body as? String else { return }
        write(line)
    }

    func write(_ line: String) {
        let data = Data("\(Date.now.formatted(.iso8601)) \(line)\n".utf8)
        if let handle = FileHandle(forWritingAtPath: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? FileManager.default.createDirectory(at: URL(filePath: file).deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file, contents: data)
        }
    }
}

extension ContentBlocker {
    // No rule list reaches the ads YouTube serves itself: its page data is edited, and a walled video is asked for again another way.
    static let youTubeScript = #"""
    (() => {
      if (!/(^|\.)youtube\.com$/.test(location.hostname)) return;

      // A replaced built-in is a proxy of the original: same name, same length, same text, nothing the page can tell apart.
      const originals = new WeakMap();
      const toString = Function.prototype.toString;
      const stand = (original, apply) => {
        const replacement = new Proxy(original, { apply });
        originals.set(replacement, original);
        return replacement;
      };
      const swap = (owner, name, apply) => { owner[name] = stand(owner[name], apply); };
      swap(Function.prototype, 'toString', (target, self, args) => Reflect.apply(target, originals.get(self) || self, args));

      // What the page answered lately: written down when a wall stays, and as it comes while Elio traces YouTube.
      const listener = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.elioYouTube;
      const recent = [];
      let told = '';
      const note = (state) => {
        const line = JSON.stringify(state);
        if (line === told) return;
        told = line;
        recent.push(new Date().toISOString().slice(11, 19) + ' ' + line);
        if (recent.length > 60) recent.shift();
        if (listener) listener.postMessage(line);
      };
      const shown = () => Array.from(document.querySelectorAll(
        'ytd-enforcement-message-view-model, yt-playability-error-supported-renderers:not([hidden]), [player-unavailable]'), (e) => e.localName);
      // YouTube's answer to a blocker comes in several shapes: these are what they carry, and the screen the page draws for them.
      const marks = ['support.google.com/youtube/answer/3037019', 'support.google.com/youtube/answer/14129599',
                     'enforcementMessageViewModel', 'EnforcementMessageViewModel'];
      const marked = (text) => marks.some((mark) => text.includes(mark));
      const drawnWall = () => Array.from(document.querySelectorAll('ytd-enforcement-message-view-model'))
        .find((e) => !e.closest('[hidden]') && (!e.checkVisibility || e.checkVisibility()));

      const adKeys = ['adPlacements', 'adSlots', 'playerAds'];
      const isAd = (entry) => {
        const watch = entry && entry.command && entry.command.reelWatchEndpoint;
        return !!(watch && watch.adClientParams && watch.adClientParams.isAd);
      };
      // Videos asked in a shape that makes YouTube start them muted when the page had not asked for it.
      const loud = new Set();
      const pruneOne = (value) => {
        for (const key of adKeys) if (key in value) delete value[key];
        const audio = value.playerConfig && value.playerConfig.audioConfig;
        if (audio && audio.muteOnStart && value.videoDetails && loud.has(value.videoDetails.videoId)) audio.muteOnStart = false;
        if (Array.isArray(value.entries)) value.entries = value.entries.filter((entry) => !isAd(entry));
      };
      const prune = (value) => {
        if (!value || typeof value !== 'object') return value;
        for (const item of Array.isArray(value) ? value : [value]) {
          if (!item || typeof item !== 'object') continue;
          pruneOne(item);
          for (const key of ['playerResponse', 'reelWatchSequenceResponse']) {
            if (item[key] && typeof item[key] === 'object') pruneOne(item[key]);
          }
        }
        return value;
      };
      swap(JSON, 'parse', (parse, self, args) => prune(Reflect.apply(parse, self, args)));
      swap(Response.prototype, 'json', (json, self, args) => Reflect.apply(json, self, args).then(prune));
      let initial;
      try {
        // The page's first player data is cleaned as it is set; the property is then a plain one again.
        Object.defineProperty(window, 'ytInitialPlayerResponse', {
          configurable: true, enumerable: true, get: () => initial,
          set: (value) => {
            initial = prune(value);
            Object.defineProperty(window, 'ytInitialPlayerResponse', { value: initial, writable: true, configurable: true, enumerable: true });
          }
        });
      } catch (e) {}

      // The answers that carry a player are also cleaned as text, whatever the page parses them with.
      const playerURL = /\/youtubei\/v1\/(player|get_watch)\b|\/watch\?|\/playlist\?list=/;
      const strip = (text) => text.includes('"adPlacements"') || text.includes('"adSlots"')
        ? text.replace(/"(adPlacements|adSlots)"/g, '"no_ads"') : text;
      swap(window, 'fetch', (fetch, self, args) => {
        const input = args[0];
        const url = typeof input === 'string' ? input : (input && input.url) || '';
        const answer = Reflect.apply(fetch, self, args);
        if (listener) answer.catch(() => note({ failed: url.slice(0, 120) }));
        if (!playerURL.test(url)) return answer;
        return answer.then((response) => response.clone().text().then((text) => {
          if (lastAsk && /\/player\b/.test(url)) {
            answeredAt = Date.now();
            setTimeout(check, 300);
          }
          note({ answer: url.split('?')[0].slice(-40), http: response.status, walled: marked(text),
                 status: (text.match(/"playabilityStatus":\{"status":"([A-Z_]+)"/) || [])[1], ads: text !== strip(text), shape });
          const clean = strip(text);
          if (clean === text) return response;
          const copy = new Response(clean, response);
          for (const key of ['url', 'type', 'redirected']) Object.defineProperty(copy, key, { value: response[key] });
          return copy;
        }, () => response));
      });
      const asked = new WeakMap();
      swap(XMLHttpRequest.prototype, 'open', (open, self, args) => {
        asked.set(self, String(args[1]));
        return Reflect.apply(open, self, args);
      });
      for (const name of ['responseText', 'response']) {
        const property = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, name);
        Object.defineProperty(XMLHttpRequest.prototype, name, { ...property, get: stand(property.get, (get, self, args) => {
          const value = Reflect.apply(get, self, args);
          if (!playerURL.test(asked.get(self) || '')) return value;
          return typeof value === 'string' ? strip(value) : prune(value);
        }) });
      }

      // A frame made on the spot would hand the page untouched copies of these.
      swap(Node.prototype, 'appendChild', (appendChild, self, args) => {
        const result = Reflect.apply(appendChild, self, args);
        try {
          const inner = args[0] instanceof HTMLIFrameElement && args[0].contentWindow;
          if (inner && inner !== window) {
            inner.fetch = window.fetch;
            inner.Request = window.Request;
          }
        } catch (e) {}
        return result;
      });

      // YouTube's check for a player that skipped its ads never gets to report.
      const judged = new WeakMap();
      swap(Promise.prototype, 'then', (then, self, args) => {
        const done = args[0];
        if (typeof done === 'function') {
          if (!judged.has(done)) {
            let reports = false;
            try { reports = toString.call(done).includes('onAbnormalityDetected'); } catch (e) {}
            judged.set(done, reports);
          }
          if (judged.get(done)) args[0] = () => {};
        }
        return Reflect.apply(then, self, args);
      });
      // With its ads gone, the player still waits out their 17 seconds.
      swap(window, 'setTimeout', (setTimeout, self, args) => {
        if (args[1] === 17000 && typeof args[0] === 'function' && toString.call(args[0]).includes('[native code]')) args[1] = 17;
        return Reflect.apply(setTimeout, self, args);
      });

      // Other shapes of the same request for a video.
      // Since late November YouTube walls 'YAHI' and starves isInlinePlaybackNoAd of any stream; a walled account gets CHANNEL refused.
      const shapes = [
        (body) => { body.params = 'oAEBogYBLg'; },
        (body) => { body.params = 'eAFgAQ'; },
        (body) => { body.params = 'YAF4AaIGAS4'; },
        (body, context) => { if (context.client && context.client.clientName === 'WEB') context.client.clientScreen = 'CHANNEL'; },
      ];
      const names = ['oaeb', 'eafg', 'yaf4', 'channel'];
      // Field 15 of a player request's params asks for a muted start, as feed previews do.
      const muted = (params) => {
        try {
          const bytes = atob(decodeURIComponent(params).replace(/-/g, '+').replace(/_/g, '/'));
          let at = 0;
          const varint = () => {
            let value = 0, shift = 0, byte;
            do { byte = bytes.charCodeAt(at++); value += (byte & 127) * 2 ** shift; shift += 7; } while (byte & 128 && at < bytes.length);
            return value;
          };
          while (at < bytes.length) {
            const key = varint(), type = key % 8;
            if (key === 15 * 8) return varint() === 1;
            if (type === 0) varint(); else if (type === 1) at += 8; else if (type === 2) at += varint(); else if (type === 5) at += 4; else return false;
          }
        } catch (e) {}
        return false;
      };
      // The shape that got this account past the wall is asked first on the next pages and visits.
      const memory = 'elio-youtube-shape';
      let remembered = -1;
      try { remembered = names.indexOf(localStorage.getItem(memory)); } catch (e) {}
      const remember = (value) => {
        if (value === remembered) return;
        remembered = value;
        try { if (value >= 0) localStorage.setItem(memory, names[value]); else localStorage.removeItem(memory); } catch (e) {}
      };
      let shape = remembered;
      // The shape each video was last asked in, -1 for none.
      const sent = new Map();
      swap(JSON, 'stringify', (stringify, self, args) => {
        const request = (value) => !!(value && typeof value === 'object' && value.videoId
            && value.playbackContext && value.playbackContext.contentPlaybackContext);
        const outer = args[0] && typeof args[0] === 'object' ? args[0] : null;
        // A click to another video asks for its player inside a larger request, next to the context.
        const value = outer && outer.context ? request(outer) ? outer : request(outer.playerRequest) ? outer.playerRequest : null : null;
        if (value) {
          sent.set(value.videoId, shape);
          if (sent.size > 50) sent.delete(sent.keys().next().value);
        }
        if (value) loud.delete(value.videoId);
        if (value && shape >= 0) {
          try {
            const quiet = muted(value.params);
            shapes[shape](value, outer.context);
            if (!quiet && muted(value.params)) loud.add(value.videoId);
            if (loud.size > 50) loud.delete(loud.values().next().value);
            const playback = value.playbackContext.contentPlaybackContext;
            if (typeof playback.referer === 'string' && !playback.referer.includes('#reloadxhr')) playback.referer += '#reloadxhr';
          } catch (e) {}
        }
        return Reflect.apply(stringify, self, args);
      });

      // While Elio asks again, the wall stays out of sight; it shows once Elio gives up.
      const veil = document.createElement('style');
      veil.textContent = 'ytd-enforcement-message-view-model, yt-playability-error-supported-renderers { visibility: hidden !important; }';
      const hide = (on) => {
        if (on && !veil.isConnected) (document.head || document.documentElement).appendChild(veil);
        if (!on && veil.isConnected) veil.remove();
      };
      if (remembered >= 0) hide(true);

      let video = null;
      let tries = 0;
      let first = 0;
      let lastAsk = 0;
      let answeredAt = 0;
      let starvedSince = 0;
      let drawnSince = 0;
      let bufferingSince = 0;
      let skipped = 0;
      const reported = {};
      // Elio's own world writes down what led to a wall, with what the page itself holds about the video.
      const report = (why, id, more) => {
        const videos = reported[why] || (reported[why] = []);
        if (videos.length >= 2 || videos.includes(id)) return;
        videos.push(id);
        const page = document.querySelector('ytd-watch-flexy, ytd-watch-grid');
        const data = (page && page.playerData) || {};
        note({ report: why, video: id, ...more, page: JSON.stringify([data.playabilityStatus, data.auxiliaryUi]).slice(0, 3000) });
        document.dispatchEvent(new CustomEvent('elio-youtube-wall', { detail: recent.join('\n') }));
      };
      const check = () => {
        if (!/^\/(watch|embed\/|shorts\/)/.test(location.pathname)) return;
        // A short opened first is walled like a video, in a player of its own.
        const short = (location.pathname.match(/^\/shorts\/([\w-]{11})/) || [])[1];
        const player = (short && document.getElementById('shorts-player')) || document.getElementById('movie_player');
        const query = new URLSearchParams(location.search);
        // The page's own first answer counts before the player has taken it in.
        const own = initial && initial.videoDetails && initial.videoDetails.videoId === (short || query.get('v')) ? initial : null;
        const response = (player && player.getPlayerResponse && player.getPlayerResponse()) || own;
        if (!response && !drawnWall()) {
          note({ page: location.pathname, player: !!player, first: initial && initial.playabilityStatus && initial.playabilityStatus.status, shown: shown() });
          return;
        }
        const details = (response && response.videoDetails) || {};
        const id = short || (location.pathname === '/watch' && query.get('v')) || details.videoId;
        if (!id) return;
        if (id !== video) {
          video = id;
          tries = 0;
          starvedSince = 0;
          drawnSince = 0;
          bufferingSince = 0;
          skipped = 0;
          hide(remembered >= 0);
        }
        const stats = player && player.getStatsForNerds ? player.getStatsForNerds() : null;
        if (stats && typeof stats.debug_info === 'string' && stats.debug_info.startsWith('SSAP, AD')) {
          // An ad stitched into the stream itself: jump to its end.
          const progress = player.getProgressState && player.getProgressState();
          if (progress && progress.duration > 0) {
            skipped += 1;
            note({ skip: id, to: progress.duration, at: progress.current });
            player.seekTo(progress.duration);
          }
          return;
        }
        // The player may still hold the video before this one: only an answer about this one counts.
        const status = (response && (!details.videoId || details.videoId === id) && response.playabilityStatus) || {};
        // The page drew the wall over a video that plays: it does not take it down by itself.
        if (status.status === 'OK' && (tries > 0 || drawnWall())) {
          if (tries === 0) report('drawn over a video that plays', id);
          const page = document.querySelector('ytd-watch-flexy[player-unavailable], ytd-watch-grid[player-unavailable]');
          if (page) {
            page.playerUnavailable = false;
            page.removeAttribute('player-unavailable');
          }
          const screen = document.querySelector('yt-playability-error-supported-renderers:not([hidden])');
          if (screen) screen.hidden = true;
          const left = drawnWall();
          if (left) left.hidden = true;
          if (stats && stats.resolution && stats.resolution !== '0x0') {
            if (tries > 0) remember(shape);
            hide(false);
          }
        }
        // The last ask gets time to be answered, and the player time to take the answer in.
        if (answeredAt > lastAsk ? Date.now() - answeredAt < 300 : Date.now() - lastAsk < 2500) return;
        const drawn = !!drawnWall();
        if (!drawn) drawnSince = 0; else if (!drawnSince) drawnSince = Date.now();
        const unplayable = status.status === 'UNPLAYABLE';
        const walled = drawn || (!!status.status && status.status !== 'OK' && marked(JSON.stringify([status, response.auxiliaryUi])));
        const state = player && player.getPlayerStateObject && player.getPlayerStateObject();
        const starved = !!(state && state.isBuffering && stats && stats.buffer_health_seconds === '0.00 s' && stats.resolution === '0x0');
        if (!starved) starvedSince = 0; else if (!starvedSince) starvedSince = Date.now();
        // A video that waits on its stream this long is what YouTube asks about with « La lecture de votre vidéo se bloque ? ».
        const buffering = !!(state && state.isBuffering) && status.status === 'OK';
        if (!buffering) bufferingSince = 0; else if (!bufferingSince) bufferingSince = Date.now();
        if (buffering && navigator.onLine && Date.now() - bufferingSince > 8000) {
          report('stalls', id, { shape, tries, skipped, stats: stats && {
            debug: String(stats.debug_info || '').slice(0, 200), health: stats.buffer_health_seconds, resolution: stats.resolution,
            codecs: stats.codecs, bandwidth: stats.bandwidth_kbps, dropped: stats.dropped_frames } });
        }
        // A player left without a single frame is YouTube's other answer to a blocker.
        const asked = sent.has(id) ? sent.get(id) : -1;
        // A shape that works streams within a second; the page's own request may take five before it gets a stream or none.
        const stuck = starved && navigator.onLine && Date.now() - starvedSince > (tries > 0 ? 2500 : asked >= 0 ? 4000 : 2000);
        note({ video: id, status: status.status, reason: status.reason, screen: JSON.stringify(status.errorScreen || null).slice(0, 900),
               walled, drawn, stuck, starved, tries, shape, shown: shown() });
        // A refusal Elio leaves alone is written down too: a wall in a shape it does not know would look like this.
        if (unplayable && !walled && tries === 0) {
          report('unplayable, left alone', id);
          hide(false);
        }
        // On an account YouTube walls, the page's own first request, which Elio cannot shape, gets no stream: no need to wait for it.
        const unshaped = tries === 0 && remembered >= 0 && asked < 0 && status.status === 'OK';
        if (!walled && !stuck && !unshaped && !(unplayable && tries > 0)) return;
        const asks = !!(player && player.loadVideoById);
        if (tries > shapes.length || !asks) {
          if (walled && (asks || Date.now() - drawnSince > 8000)) {
            report(asks ? 'stays whatever the ask' : 'no player to ask', id);
            remember(-1);
            shape = -1;
            hide(false);
          }
          return;
        }
        hide(true);
        // The remembered shape goes first, unless it is the one just turned down; the page's own request goes last.
        if (tries === 0) first = asked >= 0 ? (asked + 1) % shapes.length : Math.max(remembered, 0);
        shape = tries < shapes.length ? (first + tries) % shapes.length : -1;
        tries += 1;
        lastAsk = Date.now();
        starvedSince = 0;
        const start = (response && response.playerConfig && response.playerConfig.playbackStartConfig
          && response.playerConfig.playbackStartConfig.startSeconds) || parseInt(query.get('t'), 10) || 0;
        note({ ask: id, start, tries, shape });
        player.loadVideoById(id, start);
      };
      setInterval(check, 500);
    })();
    """#
}
