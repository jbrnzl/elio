extension ContentBlocker {
    // No rule list reaches the ads YouTube serves itself: its page data is edited, and a walled video is asked for again another way.
    static let youTubeScript = #"""
    (() => {
      if (!/(^|\.)youtube\.com$/.test(location.hostname)) return;

      // A replaced built-in still reads as built-in to the page.
      const originals = new WeakMap();
      const toString = Function.prototype.toString;
      const swap = (owner, name, make) => {
        const original = owner[name];
        const replacement = make(original);
        originals.set(replacement, original);
        owner[name] = replacement;
      };
      swap(Function.prototype, 'toString', () => function () { return toString.call(originals.get(this) || this); });

      const adKeys = ['adPlacements', 'adSlots', 'playerAds'];
      const isAd = (entry) => {
        const watch = entry && entry.command && entry.command.reelWatchEndpoint;
        return !!(watch && watch.adClientParams && watch.adClientParams.isAd);
      };
      const pruneOne = (value) => {
        for (const key of adKeys) if (key in value) delete value[key];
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
      swap(JSON, 'parse', (parse) => function () { return prune(parse.apply(this, arguments)); });
      swap(Response.prototype, 'json', (json) => function () { return json.apply(this, arguments).then(prune); });
      let initial;
      try {
        Object.defineProperty(window, 'ytInitialPlayerResponse', {
          configurable: true, get: () => initial, set: (value) => { initial = prune(value); }
        });
      } catch (e) {}

      // The answers that carry a player are also cleaned as text, whatever the page parses them with.
      const playerURL = /\/youtubei\/v1\/(player|get_watch)\b|\/watch\?|\/playlist\?list=/;
      const strip = (text) => text.includes('"adPlacements"') || text.includes('"adSlots"')
        ? text.replace(/"(adPlacements|adSlots)"/g, '"no_ads"') : text;
      swap(window, 'fetch', (fetch) => function (input) {
        const url = typeof input === 'string' ? input : (input && input.url) || '';
        const answer = fetch.apply(this, arguments);
        if (!playerURL.test(url)) return answer;
        return answer.then((response) => response.clone().text().then((text) => {
          const clean = strip(text);
          if (clean === text) return response;
          const copy = new Response(clean, response);
          for (const key of ['url', 'type', 'redirected']) Object.defineProperty(copy, key, { value: response[key] });
          return copy;
        }, () => response));
      });
      const asked = new WeakMap();
      swap(XMLHttpRequest.prototype, 'open', (open) => function (method, url) {
        asked.set(this, String(url));
        return open.apply(this, arguments);
      });
      for (const name of ['responseText', 'response']) {
        const property = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, name);
        Object.defineProperty(XMLHttpRequest.prototype, name, {
          configurable: true, enumerable: property.enumerable,
          get() {
            const value = property.get.call(this);
            if (!playerURL.test(asked.get(this) || '')) return value;
            return typeof value === 'string' ? strip(value) : prune(value);
          }
        });
      }

      // A frame made on the spot would hand the page untouched copies of these.
      swap(Node.prototype, 'appendChild', (appendChild) => function (node) {
        const result = appendChild.apply(this, arguments);
        try {
          const inner = node instanceof HTMLIFrameElement && node.contentWindow;
          if (inner && inner !== window) {
            inner.fetch = window.fetch;
            inner.Request = window.Request;
          }
        } catch (e) {}
        return result;
      });

      // YouTube's check for a player that skipped its ads never gets to report.
      const judged = new WeakMap();
      swap(Promise.prototype, 'then', (then) => function (done, failed) {
        if (typeof done === 'function') {
          if (!judged.has(done)) {
            let reports = false;
            try { reports = toString.call(done).includes('onAbnormalityDetected'); } catch (e) {}
            judged.set(done, reports);
          }
          if (judged.get(done)) done = function () {};
        }
        return then.call(this, done, failed);
      });
      // With its ads gone, the player still waits out their 17 seconds.
      swap(window, 'setTimeout', (setTimeout) => function (callback, delay) {
        const waits = delay === 17000 && typeof callback === 'function' && toString.call(callback).includes('[native code]');
        return setTimeout.apply(this, waits ? [callback, 17] : arguments);
      });

      // Other shapes of the same request for a video. The first one also comes back without ads.
      const shapes = [
        (body) => { body.params = 'oAEBogYBLg'; },
        (body) => { body.params = 'YAHI'; },
        (body) => { body.playbackContext.contentPlaybackContext.isInlinePlaybackNoAd = true; },
      ];
      let shape = -1;
      swap(JSON, 'stringify', (stringify) => function (value) {
        if (shape >= 0 && value && typeof value === 'object' && value.videoId && value.context
            && value.playbackContext && value.playbackContext.contentPlaybackContext) {
          try { shapes[shape](value); } catch (e) {}
        }
        return stringify.apply(this, arguments);
      });

      const wall = 'support.google.com/youtube/answer/3037019';
      let video = null;
      let tries = 0;
      let lastAsk = 0;
      let starvedSince = 0;
      const check = () => {
        if (!/^\/(watch|embed\/)/.test(location.pathname)) return;
        const player = document.getElementById('movie_player');
        const response = player && player.getPlayerResponse && player.getPlayerResponse();
        if (!response) return;
        const query = new URLSearchParams(location.search);
        const id = (response.videoDetails && response.videoDetails.videoId) || query.get('v');
        if (!id) return;
        if (id !== video) {
          video = id;
          tries = 0;
          starvedSince = 0;
        }
        const stats = player.getStatsForNerds ? player.getStatsForNerds() : null;
        if (stats && typeof stats.debug_info === 'string' && stats.debug_info.startsWith('SSAP, AD')) {
          // An ad stitched into the stream itself: jump to its end.
          const progress = player.getProgressState && player.getProgressState();
          if (progress && progress.duration > 0) player.seekTo(progress.duration);
          return;
        }
        const status = response.playabilityStatus || {};
        // The page drew the wall before the video came back: it does not take it down by itself.
        if (tries > 0 && status.status === 'OK') {
          const page = document.querySelector('ytd-watch-flexy[player-unavailable]');
          if (page) {
            page.playerUnavailable = false;
            page.removeAttribute('player-unavailable');
          }
          const screen = document.querySelector('yt-playability-error-supported-renderers:not([hidden])');
          if (screen) screen.hidden = true;
        }
        // The last ask gets time to be answered.
        if (Date.now() - lastAsk < 2500) return;
        const unplayable = status.status === 'UNPLAYABLE';
        const walled = unplayable && JSON.stringify(status.errorScreen || {}).includes(wall);
        const state = player.getPlayerStateObject && player.getPlayerStateObject();
        const starved = !!(state && state.isBuffering && stats && stats.buffer_health_seconds === '0.00 s' && stats.resolution === '0x0');
        if (!starved) starvedSince = 0; else if (!starvedSince) starvedSince = Date.now();
        // A player left without a single frame is YouTube's other answer to a blocker.
        const stuck = starved && navigator.onLine && Date.now() - starvedSince > 8000;
        if (!walled && !stuck && !(unplayable && tries > 0)) return;
        if (tries > shapes.length) return;
        // Once every shape has been asked, the page's own request goes last: what shows then is YouTube's own answer.
        shape = tries < shapes.length ? (shape + 1) % shapes.length : -1;
        tries += 1;
        lastAsk = Date.now();
        starvedSince = 0;
        const start = (response.playerConfig && response.playerConfig.playbackStartConfig
          && response.playerConfig.playbackStartConfig.startSeconds) || parseInt(query.get('t'), 10) || 0;
        player.loadVideoById(id, start);
      };
      setInterval(check, 500);
    })();
    """#
}
