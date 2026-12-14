// File purpose: Lightweight, WebKit-native Twitch live-stream HLS ad shield.
// Designed for zero-glitch macOS WebKit MSE playback:
// - Zero interference during normal playback (native playerType, native codecs, no localStorage hijack)
// - Clean backup-stream swapping FIRST on SSAI ad breaks (never injects mismatched BLANK_MP4 boxes)
// - Never calls player.pause()/play(), never destroys <video> via setSrc, never hard-seeks currentTime
// - Preserves Response.url/redirected/type for IVS WASM relative-URL resolution
// - Clean mute-through fallback if all backup streams carry universal SSAI ads
// - Event-driven standalone Amazon video-ad guard + CSS display-ad hiding

#pragma once

namespace slate {

inline constexpr char kTwitchAdBlockJs[] = R"SLATE_TWITCH_JS((function() {
  'use strict';
  const __slateHost = (window.location && window.location.hostname || '').toLowerCase();
  if (__slateHost !== 'twitch.tv' && !__slateHost.endsWith('.twitch.tv')) return;

  // Skip nested auxiliary iframes (auth, analytics, ads); allow only top frame or official embeds.
  let isNested = false;
  try { isNested = window.frameElement !== null; } catch (e) { isNested = true; }
  if (isNested) {
    const isEmbed = __slateHost === 'player.twitch.tv' ||
                    __slateHost === 'embed.twitch.tv' ||
                    (window.location.pathname || '').startsWith('/embed/');
    if (!isEmbed) return;
  }

  // Skip Twitch clip editor and standalone chat popouts/embeds (no live IVS player).
  const clipPath = (window.location && window.location.pathname) || '';
  if (__slateHost === 'clips.twitch.tv' ||
      /^\/[^/]+\/clip\/[^/]+/.test(clipPath) ||
      /^\/(?:popout|embed)\/[^/]+\/chat(?:\/|$)/.test(clipPath)) return;

  if (window.__slateTwitchShieldInstalled) return;
  window.__slateTwitchShieldInstalled = true;

  // 1. Instant CSS hiding for Twitch companion/display/banner ads (zero JS layout cost).
  try {
    if (!document.getElementById('__slate_twitch_ad_css__')) {
      const style = document.createElement('style');
      style.id = '__slate_twitch_ad_css__';
      style.textContent = `
        .stream-display-ad__wrapper,
        .stream-display-ad__container,
        [data-test-selector="sda-wrapper"],
        div[class*="StreamDisplayAd"],
        div[class*="DisplayAd__"],
        iframe[src*="amazon-adsystem"],
        iframe[src*="doubleclick.net"] {
          display: none !important;
          visibility: hidden !important;
          height: 0 !important;
          max-height: 0 !important;
          opacity: 0 !important;
          pointer-events: none !important;
        }
      `;
      (document.head || document.documentElement).appendChild(style);
    }
  } catch (e) {}

  // 2. Event-driven guard for standalone Amazon <video> ad elements rendered beside the player
  //    or in chat. Only matches non-blob media-amazon.com sources (the live stream always uses blob: MSE)
  //    and restores recycled <video> elements if Twitch reuses them for real content.
  function checkVideoElementForAd(vid) {
    if (!vid || vid.tagName !== 'VIDEO') return;
    let isAmazonAd = false;
    try {
      const src = vid.currentSrc || vid.getAttribute('src') || '';
      if (src && !src.startsWith('blob:')) {
        const h = new URL(src, document.location.href).hostname.toLowerCase();
        if (h === 'media-amazon.com' || h.endsWith('.media-amazon.com')) {
          isAmazonAd = true;
        }
      }
    } catch (e) {}
    if (isAmazonAd) {
      vid.style.setProperty('display', 'none', 'important');
      try { vid.muted = true; if (!vid.paused) vid.pause(); } catch (e) {}
      vid.dataset.slateAdVideoHidden = '1';
    } else if (vid.dataset.slateAdVideoHidden) {
      delete vid.dataset.slateAdVideoHidden;
      vid.style.removeProperty('display');
      try { vid.muted = false; } catch (e) {}
    }
  }
  document.addEventListener('play', function(e) { checkVideoElementForAd(e.target); }, true);
  document.addEventListener('loadeddata', function(e) { checkVideoElementForAd(e.target); }, true);

  // 3. Clean mute-through fallback when ALL backup streams carry universal SSAI ads.
  //    Never pauses, reloads, seeks, or changes playbackRate; restores exact user mute state on exit.
  let adMuteActive = false;
  let savedVideoMuted = false;
  let mutedVideoRef = null;

  function findPrimaryPlayerVideo() {
    const videos = document.getElementsByTagName('video');
    for (let i = 0; i < videos.length; i++) {
      const v = videos[i];
      if (!v || v.dataset.slateAdVideoHidden) continue;
      if ((v.currentSrc || '').startsWith('blob:') || v.closest('[data-a-target="video-player"], .video-player')) {
        return v;
      }
    }
    for (let i = 0; i < videos.length; i++) {
      if (videos[i] && !videos[i].dataset.slateAdVideoHidden) return videos[i];
    }
    return null;
  }

  function setAdMuteState(active) {
    try {
      const vid = findPrimaryPlayerVideo();
      if (active) {
        if (!adMuteActive && vid) {
          adMuteActive = true;
          savedVideoMuted = !!vid.muted;
          mutedVideoRef = vid;
          if (!vid.muted) vid.muted = true;
          vid.setAttribute('data-slate-ad-break', '1');
        } else if (adMuteActive && vid) {
          if (!vid.muted) vid.muted = true;
          if (!vid.hasAttribute('data-slate-ad-break')) vid.setAttribute('data-slate-ad-break', '1');
        }
      } else if (adMuteActive) {
        adMuteActive = false;
        const target = (mutedVideoRef && mutedVideoRef.isConnected) ? mutedVideoRef : vid;
        mutedVideoRef = null;
        if (target) {
          target.removeAttribute('data-slate-ad-break');
          if (!savedVideoMuted && target.muted) {
            target.muted = false;
          }
        }
      }
    } catch (e) {}
  }

  // 4. Read-only GQL header observer (captures auth/integrity headers for backup token requests
  //    without altering normal PlaybackAccessToken requests or playerType).
  const gqlHeadersState = {
    clientId: 'kimne78kx3ncx6brgo4mv6wki5h1ko',
    deviceId: null,
    auth: null,
    integrity: null,
    clientVersion: null,
    clientSession: null
  };
  const activeWorkers = [];

  function broadcastHeaderUpdate(key, value) {
    for (let i = 0; i < activeWorkers.length; i++) {
      try { activeWorkers[i].postMessage({ __slateTwitch: true, key, value }); } catch (e) {}
    }
  }

  const origWindowFetch = window.fetch.bind(window);
  try {
    const wrappedFetch = function(input, init) {
      try {
        const url = typeof input === 'string' ? input : (input && typeof input.url === 'string' ? input.url : '');
        if (url && url.includes('gql.twitch.tv') && init && init.headers) {
          const hdrs = init.headers;
          const readHdr = function(name) {
            if (typeof hdrs.get === 'function') return hdrs.get(name);
            if (typeof hdrs[name] === 'string') return hdrs[name];
            const lower = name.toLowerCase();
            for (const k in hdrs) {
              if (k.toLowerCase() === lower && typeof hdrs[k] === 'string') return hdrs[k];
            }
            return null;
          };
          const cid = readHdr('Client-ID');
          if (cid && cid !== gqlHeadersState.clientId) {
            gqlHeadersState.clientId = cid;
            broadcastHeaderUpdate('clientId', cid);
          }
          const did = readHdr('X-Device-Id') || readHdr('Device-ID');
          if (did && did !== gqlHeadersState.deviceId) {
            gqlHeadersState.deviceId = did;
            broadcastHeaderUpdate('deviceId', did);
          }
          const auth = readHdr('Authorization');
          if (auth && auth !== gqlHeadersState.auth) {
            gqlHeadersState.auth = auth;
            broadcastHeaderUpdate('auth', auth);
          }
          const integrity = readHdr('Client-Integrity');
          if (integrity && integrity !== gqlHeadersState.integrity) {
            gqlHeadersState.integrity = integrity;
            broadcastHeaderUpdate('integrity', integrity);
          }
          const cver = readHdr('Client-Version');
          if (cver && cver !== gqlHeadersState.clientVersion) {
            gqlHeadersState.clientVersion = cver;
            broadcastHeaderUpdate('clientVersion', cver);
          }
          const csess = readHdr('Client-Session-Id');
          if (csess && csess !== gqlHeadersState.clientSession) {
            gqlHeadersState.clientSession = csess;
            broadcastHeaderUpdate('clientSession', csess);
          }
        }
      } catch (e) {}
      return origWindowFetch.apply(window, arguments);
    };
    wrappedFetch.toString = function() { return 'function fetch() { [native code] }'; };
    window.fetch = wrappedFetch;
  } catch (e) {}

  async function handleWorkerGqlRequest(req) {
    const controller = new AbortController();
    const timer = setTimeout(function() { controller.abort(); }, 4000);
    try {
      const resp = await origWindowFetch(req.url, {
        method: 'POST',
        headers: req.headers,
        body: req.body,
        signal: controller.signal
      });
      clearTimeout(timer);
      const body = await resp.text();
      return { id: req.id, ok: resp.ok, status: resp.status, body };
    } catch (err) {
      clearTimeout(timer);
      return { id: req.id, ok: false, status: 0, error: err && err.message ? err.message : 'failed' };
    }
  }

  // 5. Worker-side clean HLS backup-stream swapper (injected ONLY into Twitch's IVS WASM worker).
  //    Zero BLANK_MP4 injection, zero MEDIA-SEQUENCE rewind, zero player teardown.
  function buildWorkerHookSource(initHeaders) {
    return `(function() {
  'use strict';
  if (self.__slateTwitchWorkerShield) return;
  self.__slateTwitchWorkerShield = true;

  const realFetch = self.fetch.bind(self);
  const AD_SIGNIFIERS = [
    'stitched-ad',
    'twitch-stitched',
    'EXT-X-CUE-OUT',
    'EXT-X-DATERANGE:CLASS="twitch-maf-ad"',
    'EXT-X-DATERANGE:CLASS="twitch-trigger"'
  ];
  const AD_URL_REWRITE = /(X-TV-TWITCH-AD(?:-[A-Z]+)*-URLS?=")[^"]*(")/g;
  const BACKUP_TYPES = ['embed', 'popout', 'site', 'mobile_web', 'autoplay'];

  const hdrState = ${JSON.stringify(initHeaders)};
  const streamInfos = Object.create(null);
  const streamByUrl = Object.create(null);
  const pendingGql = new Map();
  let gqlSeq = 1;

  self.addEventListener('message', function(ev) {
    const d = ev && ev.data;
    if (!d || d.__slateTwitch !== true) return;
    if (d.key === 'gqlResponse') {
      const entry = pendingGql.get(d.id);
      if (entry) {
        pendingGql.delete(d.id);
        clearTimeout(entry.timer);
        entry.resolve(d.payload);
      }
      return;
    }
    if (d.key && Object.prototype.hasOwnProperty.call(hdrState, d.key)) {
      hdrState[d.key] = d.value;
    }
  });

  function postMain(key, value) {
    try { self.postMessage({ __slateTwitch: true, key, value }); } catch (e) {}
  }

  function makePreservedResponse(bodyText, origResp, fallbackUrl) {
    const headers = new Headers(origResp && origResp.headers ? origResp.headers : undefined);
    headers.delete('content-length');
    const resp = new Response(bodyText, {
      status: (origResp && origResp.status) || 200,
      statusText: (origResp && origResp.statusText) || 'OK',
      headers
    });
    try {
      Object.defineProperties(resp, {
        url: { value: (origResp && origResp.url) || fallbackUrl || '', configurable: true },
        redirected: { value: !!(origResp && origResp.redirected), configurable: true },
        type: { value: (origResp && origResp.type) || 'cors', configurable: true }
      });
    } catch (e) {}
    return resp;
  }

  function hasAdTags(text) {
    for (let i = 0; i < AD_SIGNIFIERS.length; i++) {
      if (text.indexOf(AD_SIGNIFIERS[i]) !== -1) return true;
    }
    return false;
  }

  function parseAttrs(line) {
    const out = Object.create(null);
    const idx = line.indexOf(':');
    const body = idx !== -1 ? line.slice(idx + 1) : line;
    const re = /([A-Z0-9-]+)=("([^"]*)"|[^,]*)/g;
    let m;
    while ((m = re.exec(body)) !== null) {
      out[m[1]] = m[3] !== undefined ? m[3] : m[2];
    }
    return out;
  }

  function codecFamily(codecs) {
    if (!codecs) return 'unknown';
    const parts = String(codecs).toLowerCase().split(',');
    for (let i = 0; i < parts.length; i++) {
      const c = parts[i].trim();
      if (c.startsWith('avc')) return 'avc';
      if (c.startsWith('hev') || c.startsWith('hvc')) return 'hevc';
      if (c.startsWith('av0')) return 'av1';
    }
    return 'unknown';
  }

  function findMatchingVariantUrl(masterText, targetRes) {
    const lines = masterText.split(/\\r?\\n/);
    const dims = (targetRes && targetRes.resolution) ? targetRes.resolution.split('x').map(Number) : [1920, 1080];
    const targetArea = (dims[0] || 1920) * (dims[1] || 1080);
    const targetFamily = (targetRes && targetRes.family) || 'avc';

    let bestSameCodec = null, bestSameDiff = Infinity;
    let bestAny = null, bestAnyDiff = Infinity;

    for (let i = 0; i < lines.length - 1; i++) {
      if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
      const next = lines[i + 1].trim();
      if (!next || next.startsWith('#')) continue;
      const attrs = parseAttrs(lines[i]);
      const res = attrs['RESOLUTION'] || '';
      const fam = codecFamily(attrs['CODECS'] || '');
      const rd = res ? res.split('x').map(Number) : [0, 0];
      const diff = Math.abs(((rd[0] || 0) * (rd[1] || 0)) - targetArea);

      // Prefer exact codec family (prevents WebKit MSE codec-change glitch); otherwise AVC.
      if ((fam === targetFamily || (targetFamily !== 'avc' && fam === 'avc')) && diff < bestSameDiff) {
        bestSameDiff = diff;
        bestSameCodec = next;
      }
      if (diff < bestAnyDiff) {
        bestAnyDiff = diff;
        bestAny = next;
      }
    }
    return bestSameCodec || bestAny;
  }

  function cleanAdMetadataOnly(text) {
    const lines = text.split(/\\r?\\n/);
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (line.indexOf('X-TV-TWITCH-AD') !== -1) {
        lines[i] = line.replace(AD_URL_REWRITE, '$1https://twitch.tv$2');
      }
      if (line.startsWith('#EXT-X-DATERANGE:') &&
          (line.indexOf('stitched-ad') !== -1 || line.indexOf('twitch-stitched') !== -1 || line.indexOf('twitch-maf-ad') !== -1)) {
        lines[i] = '';
      }
    }
    return lines.join('\\n');
  }

  function requestGqlToken(channelName, playerType) {
    const headers = {
      'Client-ID': hdrState.clientId || 'kimne78kx3ncx6brgo4mv6wki5h1ko',
      'Content-Type': 'application/json'
    };
    if (hdrState.deviceId) headers['X-Device-Id'] = hdrState.deviceId;
    if (hdrState.auth) headers['Authorization'] = hdrState.auth;
    if (hdrState.integrity) headers['Client-Integrity'] = hdrState.integrity;
    if (hdrState.clientVersion) headers['Client-Version'] = hdrState.clientVersion;
    if (hdrState.clientSession) headers['Client-Session-Id'] = hdrState.clientSession;

    const body = JSON.stringify({
      operationName: 'PlaybackAccessToken',
      variables: {
        isLive: true,
        login: channelName,
        isVod: false,
        vodID: '',
        playerType: playerType,
        platform: playerType === 'autoplay' ? 'android' : 'web'
      },
      extensions: {
        persistedQuery: {
          version: 1,
          sha256Hash: 'ed230aa1e33e07eebb8928504583da78a5173989fadfb1ac94be06a04f3cdbe9'
        }
      }
    });

    return new Promise(function(resolve) {
      const id = 'gql_' + (gqlSeq++);
      const timer = setTimeout(function() {
        pendingGql.delete(id);
        resolve(null);
      }, 4500);
      pendingGql.set(id, { resolve, timer });
      postMain('gqlRequest', { id, url: 'https://gql.twitch.tv/gql', headers, body });
    });
  }

  async function fetchCleanBackupPlaylist(info, targetRes) {
    const order = BACKUP_TYPES.slice();
    if (info.pinnedBackup) {
      const idx = order.indexOf(info.pinnedBackup);
      if (idx > 0) { order.splice(idx, 1); order.unshift(info.pinnedBackup); }
    }
    const now = Date.now();

    for (let i = 0; i < order.length; i++) {
      const pt = order[i];
      const failedAt = info.failedBackups.get(pt);
      if (failedAt && (now - failedAt) < 5000) continue;

      for (let attempt = 0; attempt < 2; attempt++) {
        let masterText = info.backupMasters[pt];
        let fresh = false;
        if (!masterText) {
          fresh = true;
          const tokRes = await requestGqlToken(info.channel, pt);
          if (!tokRes || !tokRes.ok || !tokRes.body) {
            info.failedBackups.set(pt, Date.now());
            break;
          }
          let parsed;
          try { parsed = JSON.parse(tokRes.body); } catch (e) { parsed = null; }
          const spat = parsed && ((parsed.data && parsed.data.streamPlaybackAccessToken) || parsed.streamPlaybackAccessToken);
          if (!spat || !spat.signature || !spat.value) {
            info.failedBackups.set(pt, Date.now());
            break;
          }
          try {
            const usherUrl = new URL('https://usher.ttvnw.net/api/' + (info.v2 ? 'v2/' : '') + 'channel/hls/' + info.channel + '.m3u8' + info.usherSearch);
            usherUrl.searchParams.set('sig', spat.signature);
            usherUrl.searchParams.set('token', spat.value);
            usherUrl.searchParams.delete('parent_domains');
            const mResp = await realFetch(usherUrl.href);
            if (mResp.status !== 200) {
              info.failedBackups.set(pt, Date.now());
              break;
            }
            masterText = info.backupMasters[pt] = await mResp.text();
          } catch (e) {
            info.failedBackups.set(pt, Date.now());
            break;
          }
        }

        const variantUrl = findMatchingVariantUrl(masterText, targetRes);
        if (!variantUrl) {
          info.backupMasters[pt] = null;
          if (fresh) break;
          continue;
        }
        try {
          const vResp = await realFetch(variantUrl);
          if (vResp.status === 200) {
            const m3u8 = await vResp.text();
            if (m3u8 && !hasAdTags(m3u8) && m3u8.indexOf('#EXTINF') !== -1) {
              if (pt !== 'autoplay') info.pinnedBackup = pt;
              return { text: m3u8, playerType: pt };
            }
          }
        } catch (e) {}
        // Cached master stale or now carrying ads — refresh once if it was cached, otherwise try next type.
        info.backupMasters[pt] = null;
        if (fresh) break;
      }
    }
    return null;
  }

  function lookupStream(urlStr) {
    return streamByUrl[urlStr] || streamByUrl[urlStr.split('?')[0]] || null;
  }

  function lookupVariant(info, urlStr) {
    if (!info || !info.variants) return null;
    return info.variants[urlStr] || info.variants[urlStr.split('?')[0]] || null;
  }

  function registerMasterPlaylist(urlStr, text) {
    let parsed;
    try { parsed = new URL(urlStr); } catch (e) { return; }
    const m = parsed.pathname.match(/([^/]+)(?=\\.\\w+$)/);
    if (!m || !m[1]) return;
    const channel = m[1].toLowerCase();
    // Prune stale variant URL entries if user hopped across many channels in one tab.
    const existingKeys = Object.keys(streamByUrl);
    if (existingKeys.length > 200) {
      for (let k = 0; k < existingKeys.length; k++) delete streamByUrl[existingKeys[k]];
    }
    const info = {
      channel,
      v2: urlStr.indexOf('/api/v2/') !== -1,
      usherSearch: parsed.search || '',
      variants: Object.create(null),
      backupMasters: Object.create(null),
      failedBackups: new Map(),
      pinnedBackup: (streamInfos[channel] && streamInfos[channel].pinnedBackup) || null,
      inAdBreak: false,
      cleanPolls: 0
    };
    const lines = text.split(/\\r?\\n/);
    for (let i = 0; i < lines.length - 1; i++) {
      if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
      const next = lines[i + 1].trim();
      if (!next || next.startsWith('#')) continue;
      const attrs = parseAttrs(lines[i]);
      const vMeta = {
        resolution: attrs['RESOLUTION'] || '1920x1080',
        family: codecFamily(attrs['CODECS'] || '')
      };
      const baseNext = next.split('?')[0];
      info.variants[next] = vMeta;
      info.variants[baseNext] = vMeta;
      streamByUrl[next] = info;
      streamByUrl[baseNext] = info;
    }
    streamInfos[channel] = info;
  }

  async function processMediaPlaylist(urlStr, text, origResp) {
    const info = lookupStream(urlStr);
    if (!info) return makePreservedResponse(text, origResp, urlStr);

    const adPresent = hasAdTags(text);
    if (!adPresent) {
      if (info.inAdBreak) {
        info.cleanPolls++;
        if (info.cleanPolls >= 2) {
          info.inAdBreak = false;
          info.cleanPolls = 0;
          info.failedBackups.clear();
          postMain('adMute', false);
        }
      }
      return makePreservedResponse(text, origResp, urlStr);
    }

    info.inAdBreak = true;
    info.cleanPolls = 0;

    // Detect whether any non-live SSAI ad segments are actually stitched into this playlist.
    const lines = text.split(/\\r?\\n/);
    let hasNonLiveSegment = false;
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].startsWith('#EXTINF') && lines[i].indexOf(',live') === -1) {
        hasNonLiveSegment = true;
        break;
      }
    }

    // CSAI-only fast path: all media segments are already live — just strip tracking/banner tags.
    if (!hasNonLiveSegment) {
      postMain('adMute', false);
      return makePreservedResponse(cleanAdMetadataOnly(text), origResp, urlStr);
    }

    // SSAI stitched ad break: swap cleanly to an ad-free backup stream (zero MSE corruption).
    const targetRes = lookupVariant(info, urlStr);
    const backup = await fetchCleanBackupPlaylist(info, targetRes);
    if (backup && backup.text) {
      postMain('adMute', false);
      return makePreservedResponse(backup.text, origResp, urlStr);
    }

    // Universal SSAI fallback: never feed bogus BLANK_MP4 or rewind MEDIA-SEQUENCE.
    // Let the valid HLS timeline play uninterrupted while silently muting until live returns.
    postMain('adMute', true);
    return makePreservedResponse(cleanAdMetadataOnly(text), origResp, urlStr);
  }

  self.fetch = async function(input, options) {
    const urlStr = typeof input === 'string' ? input : (input && typeof input.url === 'string' ? input.url : '');
    if (!urlStr) return realFetch.apply(self, arguments);

    const trimmed = urlStr.trimEnd();
    // 1) Master playlist registration (read-only — never mutates master playlist or codecs)
    if (trimmed.indexOf('/channel/hls/') !== -1 && trimmed.indexOf('picture-by-picture') === -1) {
      const resp = await realFetch(input, options);
      if (resp && resp.status === 200) {
        try {
          const text = await resp.text();
          registerMasterPlaylist(trimmed, text);
          return makePreservedResponse(text, resp, trimmed);
        } catch (e) {}
      }
      return resp;
    }

    // 2) Tracked media playlist (.m3u8 / LL-HLS) interception
    const trackedInfo = lookupStream(trimmed);
    if (trackedInfo) {
      const resp = await realFetch(input, options);
      if (resp && resp.status === 200) {
        try {
          const text = await resp.text();
          // Ultra-fast zero-work path when outside any ad break and no ad markers exist
          if (!trackedInfo.inAdBreak && !hasAdTags(text)) {
            return makePreservedResponse(text, resp, trimmed);
          }
          return await processMediaPlaylist(trimmed, text, resp);
        } catch (e) {}
      }
      return resp;
    }

    return realFetch.apply(self, arguments);
  };
})();`;
  }

  // 6. Track ONLY Twitch IVS player worker blobs + protect their blob URLs from early revocation.
  const OrigBlob = window.Blob;
  const trackedBlobSources = new WeakMap();
  const blobUrlToSource = new Map();
  const protectedBlobUrls = new Set();

  try {
    if (typeof OrigBlob === 'function') {
      const TrackedBlob = function(parts, options) {
        const blob = new OrigBlob(parts, options);
        try {
          if (Array.isArray(parts) && parts.length > 0 && parts.length <= 4) {
            let joined = '';
            let ok = true;
            for (let i = 0; i < parts.length; i++) {
              if (typeof parts[i] !== 'string' || parts[i].length > 8192) { ok = false; break; }
              joined += parts[i];
            }
            if (ok && joined.length > 0 && joined.length <= 8192 &&
                (joined.includes('amazon-ivs') || joined.includes('wasmworker'))) {
              trackedBlobSources.set(blob, joined);
            }
          }
        } catch (e) {}
        return blob;
      };
      TrackedBlob.prototype = OrigBlob.prototype;
      Object.setPrototypeOf(TrackedBlob, OrigBlob);
      window.Blob = TrackedBlob;
    }

    const origCreateObjectURL = URL.createObjectURL.bind(URL);
    URL.createObjectURL = function(obj) {
      const u = origCreateObjectURL(obj);
      try {
        const src = trackedBlobSources.get(obj);
        if (src) {
          blobUrlToSource.set(u, src);
          protectedBlobUrls.add(u);
          setTimeout(function() { blobUrlToSource.delete(u); }, 30000);
        }
      } catch (e) {}
      return u;
    };

    const origRevokeObjectURL = URL.revokeObjectURL.bind(URL);
    URL.revokeObjectURL = function(u) {
      if (protectedBlobUrls.has(u)) {
        setTimeout(function() {
          protectedBlobUrls.delete(u);
          try { origRevokeObjectURL(u); } catch (e) {}
        }, 8000);
        return;
      }
      return origRevokeObjectURL(u);
    };
  } catch (e) {}

  // 7. Wrap window.Worker ONLY for Twitch's IVS WASM player worker.
  try {
    const OrigWorker = window.Worker;
    if (typeof OrigWorker === 'function') {
      const WrappedWorker = class extends OrigWorker {
        constructor(scriptURL, options) {
          const urlStr = typeof scriptURL === 'string' ? scriptURL : (scriptURL ? String(scriptURL) : '');
          let ivsSource = blobUrlToSource.get(urlStr) || null;

          // Fallback check only for blob: URLs not seen via Blob wrapper
          if (!ivsSource && urlStr.startsWith('blob:')) {
            try {
              const xhr = new XMLHttpRequest();
              xhr.open('GET', urlStr, false);
              xhr.overrideMimeType('text/javascript');
              xhr.send();
              if (xhr.status === 200 && xhr.responseText &&
                  (xhr.responseText.includes('amazon-ivs') || xhr.responseText.includes('wasmworker'))) {
                ivsSource = xhr.responseText;
              }
            } catch (e) {}
          }

          if (!ivsSource) {
            super(scriptURL, options);
            return;
          }

          const hookSrc = buildWorkerHookSource(gqlHeadersState);
          const mergedBlob = new OrigBlob([hookSrc, '\n;\n', ivsSource], { type: 'application/javascript' });
          const mergedUrl = URL.createObjectURL(mergedBlob);
          super(mergedUrl, options);
          setTimeout(function() { try { URL.revokeObjectURL(mergedUrl); } catch (e) {} }, 10000);

          activeWorkers.push(this);
          if (activeWorkers.length > 4) activeWorkers.shift();

          const selfWorker = this;
          this.addEventListener('message', function(ev) {
            const d = ev && ev.data;
            if (!d || d.__slateTwitch !== true) return;
            if (d.key === 'gqlRequest' && d.value) {
              handleWorkerGqlRequest(d.value).then(function(payload) {
                try {
                  selfWorker.postMessage({ __slateTwitch: true, key: 'gqlResponse', id: d.value.id, payload });
                } catch (e) {}
              });
            } else if (d.key === 'adMute') {
              setAdMuteState(!!d.value);
            }
          });
        }
      };
      window.Worker = WrappedWorker;
    }
  } catch (e) {}
})();)SLATE_TWITCH_JS";

} // namespace slate
