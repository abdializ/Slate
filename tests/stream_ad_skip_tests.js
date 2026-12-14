// File purpose: Checks streaming-ad helper behavior against mocked players, including restoration
// of sound and speed. Tests document the behavior they assert; they do not change production
// browser behavior.

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../engine/webkit_shields.mm'), 'utf8');
const match = source.match(/kStreamAdDefuserSource = @R"JS\((\s*\(function\(\) \{[\s\S]*?)\)JS";/);
assert.ok(match, 'streaming handler source is present');
// Slate note: The harness executes extracted JavaScript with mock browser objects; these assertions are
// component checks, not proof of live-site compatibility.
new vm.Script(match[1]);

function runScenario(hostname, adSelector, encrypted = false, opts = {}) {
  let mutation; let flush; let observerOptions;
  let adActive = true;
  let tick;
  let adClicks = 0;
  let introClicks = 0;
  const visible = {
    textContent: 'Skip ad',
    className: '',
    disabled: false,
    getAttribute: () => null,
    getBoundingClientRect: () => ({ width: 40, height: 20 }),
    matches: () => true,
    click: () => { adClicks++; }
  };
  const intro = {
    ...visible,
    textContent: 'Skip intro',
    matches: () => false,
    click: () => { introClicks++; }
  };
  const attributes = new Set();
  const preservePlayback = encrypted || hostname === 'www.disneyplus.com';
  const expectLiveNoAccel = !!opts.expectLive || hostname === 'www.twitch.tv' || hostname === 'kick.com' || hostname === 'pluto.tv';
  const video = { paused: false, ended: false, muted: false, playbackRate: 1,
    duration: opts.duration,
    mediaKeys: encrypted ? {} : null,
    hasAttribute: name => attributes.has(name),
    setAttribute: name => attributes.add(name), removeAttribute: name => attributes.delete(name) };
  const hidden = {...visible, getBoundingClientRect: () => ({width:0,height:0})};
  const document = {
    contentType: 'text/html', readyState: 'complete', body: {},
    querySelector: (selector) => {
      if (opts.ytLive && selector.includes('.ytp-live')) return visible;
      return adActive && selector.includes(adSelector) ? visible : null;
    },
    querySelectorAll: selector => selector.includes(adSelector) ? (adActive ? [hidden,visible] : []) : (/skip/i.test(selector) ? [visible,intro] : []),
    getElementsByTagName: () => [video],
    addEventListener: () => {}
  };
  const origFetch = () => Promise.resolve({});
  const origParse = JSON.parse;
  const jsonObj = { parse: origParse, stringify: JSON.stringify };
  const window = {
    location: { hostname, pathname: '/watch' },
    fetch: origFetch,
    getComputedStyle: () => ({ display: 'block', visibility: 'visible', opacity: '1', pointerEvents: 'auto' })
  };
  const context = { window, document, MutationObserver: class { constructor(fn) { mutation=fn; } observe(root,options) { observerOptions=options; } },
    setInterval: (fn) => { tick = fn; }, setTimeout: fn => { flush=fn; return 1; },
    Request: class {}, Response: undefined, XMLHttpRequest: undefined,
    Date, Object, Array, Number, JSON: jsonObj, WeakSet };
  vm.runInNewContext(match[1], context);
  assert.equal(adClicks, 1, `${hostname}: ad skip clicked`);
  // Slate note: Ad skipping must not accidentally click a separate Skip Intro control.
  assert.equal(introClicks, 0, `${hostname}: intro left alone`);
  assert.equal(video.muted, !preservePlayback, `${hostname}: audio is changed only on supported unencrypted players`);
  assert.equal(video.playbackRate, preservePlayback || expectLiveNoAccel ? 1 : 16,
    `${hostname}: only finite VOD ads accelerated`);
  if (opts.expectNativeJson) {
    assert.equal(jsonObj.parse, origParse, `${hostname}: live-chat JSON.parse must stay native`);
    assert.equal(window.fetch, origFetch, `${hostname}: live-chat window.fetch must stay native`);
  }
  assert.ok(attributes.has('data-slate-ad-break'), 'ad state is shared with the isolated media monitor');
  assert.ok(observerOptions.attributes, 'ad indicator attribute changes are observed');
  adActive = false;
  mutation(); flush();
  assert.ok(!attributes.has('data-slate-ad-break'), 'ad marker is cleared as soon as indicators disappear');
  assert.equal(video.muted, false, `${hostname}: sound restored after ad`);
  assert.equal(video.playbackRate, 1, `${hostname}: speed restored after ad`);
}

runScenario('play.hbomax.com', '[data-testid*="ad-countdown"]');
runScenario('play.max.com', '[data-testid*="ad-break"]');
runScenario('www.youtube.com', '#movie_player.ad-showing', false, { duration: 300 });
runScenario('www.youtube.com', '#movie_player.ad-showing', false, { duration: Infinity, expectLive: true });
runScenario('www.youtube.com', '#movie_player.ad-showing', false, { ytLive: true, expectLive: true });
runScenario('www.twitch.tv', '[data-a-target="video-ad-label"]', false, { expectLive: true, expectNativeJson: true });
runScenario('kick.com', '[data-testid="ad-countdown"]', false, { duration: Infinity, expectLive: true, expectNativeJson: true });
runScenario('rumble.com', '.rumbles-ad-countdown', false, { duration: Infinity, expectLive: true, expectNativeJson: true });
runScenario('pluto.tv', '[class*="ad-timer"]', false, { expectLive: true });
runScenario('www.disneyplus.com', '[class*="ad-timer"]');
runScenario('play.max.com', '[data-testid*="ad-break"]', true);

// Verify native WebKit Twitch HLS shield (engine/twitch_adblock_js.h):
// - Zero BLANK_MP4 / PlayerBufferingFix / setSrc teardown
// - Preserves Response.url, swaps cleanly to backup on SSAI, and clean mute-through on universal SSAI
async function verifyTwitchHlsShield() {
  const twHeader = fs.readFileSync(path.join(__dirname, '../engine/twitch_adblock_js.h'), 'utf8');
  const twMatch = twHeader.match(/kTwitchAdBlockJs\[\] = R"SLATE_TWITCH_JS\(([\s\S]*?)\)SLATE_TWITCH_JS";/);
  assert.ok(twMatch, 'Twitch HLS shield source is present');
  const twSrc = twMatch[1];
  const twCodeOnly = twSrc.replace(/\/\/[^\n]*/g, '');
  assert.ok(!twCodeOnly.includes('BLANK_MP4'), 'Must never inject BLANK_MP4 into WebKit MSE');
  assert.ok(!twCodeOnly.includes('isNewMediaPlayerInstance'), 'Must never destroy <video> via hard setSrc reload');
  assert.ok(!twCodeOnly.includes('PlayerBufferingFix'), 'Must never run polling pause/play buffer monitor');
  new vm.Script(twSrc);

  // Spin up simulated Twitch page + IVS worker to verify real playlist & fallback paths
  const docListeners = {};
  const primaryVideo = {
    tagName: 'VIDEO', currentSrc: 'blob:https://www.twitch.tv/live-1', muted: false, paused: false,
    isConnected: true, dataset: {}, style: { setProperty(){}, removeProperty(){} },
    attrs: new Set(),
    closest: () => ({}),
    getAttribute(k) { return k === 'src' ? this.currentSrc : null; },
    hasAttribute(k) { return this.attrs.has(k); },
    setAttribute(k) { this.attrs.add(k); },
    removeAttribute(k) { this.attrs.delete(k); }
  };
  const adVideo = {
    tagName: 'VIDEO', currentSrc: 'https://m.media-amazon.com/ad-clip.mp4', muted: false, paused: false,
    isConnected: true, dataset: {}, style: { props: {}, setProperty(k,v){this.props[k]=v;}, removeProperty(k){delete this.props[k];} },
    pause() { this.paused = true; },
    getAttribute(k) { return k === 'src' ? this.currentSrc : null; }
  };
  let capturedWorkerSource = null;
  let capturedWorkerInstance = null;
  let lastGqlBody = null;
  const masterPlaylist = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="avc1.4D4029,mp4a.40.2"\nhttps://video-edge.ttvnw.net/v1/playlist/main1080.m3u8\n';
  const backupMaster = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="avc1.4D4029,mp4a.40.2"\nhttps://video-edge.ttvnw.net/v1/playlist/backup1080.m3u8\n';
  const cleanMedia = '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:100\n#EXTINF:2.0,live\nhttps://cdn/seg100.ts\n';
  const csaiMedia = '#EXTM3U\n#EXT-X-DATERANGE:ID="stitched-ad-1",CLASS="twitch-stitched-ad",X-TV-TWITCH-AD-CLICK-TRACKING-URLS="https://ad.example/click"\n#EXTINF:2.0,live\nhttps://cdn/seg101.ts\n';
  const ssaiMedia = '#EXTM3U\n#EXT-X-DATERANGE:ID="stitched-ad-2",CLASS="twitch-stitched-ad"\n#EXTINF:2.0,Amazon|12345\nhttps://cdn/ad1.ts\n';
  const cleanBackupMedia = '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:102\n#EXTINF:2.0,live\nhttps://cdn/backup102.ts\n';

  let mainMediaMode = 'clean';
  let backupMode = 'clean';
  const blobStore = new Map();
  let blobSeq = 1;
  class FakeBlob {
    constructor(parts, opts) { this.parts = parts; this.opts = opts; }
  }
  const FakeURL = class extends URL {};
  FakeURL.createObjectURL = (b) => { const u = 'blob:https://www.twitch.tv/w' + (blobSeq++); blobStore.set(u, b); return u; };
  FakeURL.revokeObjectURL = () => {};

  const workerListeners = [];
  const mainListeners = [];
  class FakeWorker {
    constructor(url) {
      const b = blobStore.get(url);
      capturedWorkerSource = b ? b.parts.join('') : null;
      capturedWorkerInstance = this;
    }
    addEventListener(type, fn) { if (type === 'message') mainListeners.push(fn); }
    postMessage(data) {
      for (const fn of workerListeners) fn({ data });
    }
  }
  const fakeWindowFetch = async (url, init) => {
    if (String(url).includes('gql.twitch.tv')) {
      lastGqlBody = init && init.body;
      return {
        ok: true, status: 200,
        text: async () => JSON.stringify({ data: { streamPlaybackAccessToken: { signature: 'sig1', value: 'tok1' } } })
      };
    }
    return { ok: true, status: 200, text: async () => '' };
  };
  const unrefTimeout = (fn, ms) => { const t = setTimeout(fn, ms); if (t && t.unref) t.unref(); return t; };
  const pageCtx = {
    window: {
      location: { hostname: 'www.twitch.tv', pathname: '/streamer', href: 'https://www.twitch.tv/streamer' },
      frameElement: null,
      fetch: fakeWindowFetch,
      Blob: FakeBlob,
      Worker: FakeWorker
    },
    document: {
      location: { href: 'https://www.twitch.tv/streamer' },
      head: { appendChild(){} },
      documentElement: { appendChild(){} },
      getElementById: () => null,
      createElement: () => ({ style: {} }),
      getElementsByTagName: () => [primaryVideo, adVideo],
      addEventListener: (ev, fn) => { docListeners[ev] = fn; }
    },
    URL: FakeURL, Blob: FakeBlob, Worker: FakeWorker,
    AbortController, Headers, Response, Map, Set, WeakMap, JSON, Date, Object, Array, Promise,
    setTimeout: unrefTimeout, clearTimeout
  };
  vm.runInNewContext(twSrc, pageCtx);

  // 1) Normal GQL PlaybackAccessToken must NOT rewrite playerType='site' to 'popout'
  await pageCtx.window.fetch('https://gql.twitch.tv/gql', {
    method: 'POST',
    headers: { 'Client-ID': 'cid1', 'Authorization': 'OAuth secret' },
    body: JSON.stringify({ operationName: 'PlaybackAccessToken', variables: { playerType: 'site' } })
  });
  assert.ok(lastGqlBody.includes('"playerType":"site"'), 'Normal PlaybackAccessToken playerType must stay untouched');

  // 2) Standalone Amazon video ad hidden+muted, and restored when recycled
  docListeners.play({ target: adVideo });
  assert.equal(adVideo.muted, true, 'Amazon ad <video> muted');
  assert.equal(adVideo.paused, true, 'Amazon ad <video> paused');
  assert.equal(adVideo.dataset.slateAdVideoHidden, '1', 'Amazon ad <video> hidden');
  adVideo.currentSrc = 'blob:https://www.twitch.tv/recycled';
  docListeners.loadeddata({ target: adVideo });
  assert.equal(adVideo.muted, false, 'Recycled <video> restored');
  assert.equal(adVideo.dataset.slateAdVideoHidden, undefined, 'Recycled <video> unhidden');

  // 3) Instantiate IVS worker and verify clean passthrough, CSAI metadata strip, SSAI backup swap, and universal-SSAI mute-through
  const ivsBlob = new pageCtx.window.Blob(['/* amazon-ivs wasmworker */'], { type: 'application/javascript' });
  const ivsUrl = FakeURL.createObjectURL(ivsBlob);
  new pageCtx.window.Worker(ivsUrl);
  assert.ok(capturedWorkerSource && capturedWorkerSource.includes('__slateTwitchWorkerShield'), 'IVS worker intercepted');

  const workerFetchBase = async (url) => {
    const u = String(url);
    const mk = (body) => {
      const r = new Response(body, { status: 200, headers: { 'content-type': 'application/vnd.apple.mpegurl' } });
      Object.defineProperty(r, 'url', { value: u, configurable: true });
      return r;
    };
    if (u.includes('usher.ttvnw.net/api/channel/hls/streamer.m3u8')) {
      return mk(u.includes('sig=sig1') ? backupMaster : masterPlaylist);
    }
    if (u.includes('main1080.m3u8')) {
      return mk(mainMediaMode === 'clean' ? cleanMedia : (mainMediaMode === 'csai' ? csaiMedia : ssaiMedia));
    }
    if (u.includes('backup1080.m3u8')) {
      return mk(backupMode === 'clean' ? cleanBackupMedia : ssaiMedia);
    }
    return mk('');
  };
  const workerSelf = {
    fetch: workerFetchBase,
    addEventListener(type, fn) { if (type === 'message') workerListeners.push(fn); },
    postMessage(data) { for (const fn of mainListeners) fn({ data }); }
  };
  const workerCtx = {
    self: workerSelf, URL, Headers, Response, Map, Set, JSON, Date, Object, Array, Promise, Math,
    setTimeout, clearTimeout
  };
  vm.runInNewContext(capturedWorkerSource, workerCtx);

  const mResp = await workerSelf.fetch('https://usher.ttvnw.net/api/channel/hls/streamer.m3u8?allow_source=true');
  assert.equal(mResp.url, 'https://usher.ttvnw.net/api/channel/hls/streamer.m3u8?allow_source=true', 'Master playlist Response.url preserved');

  // CSAI-only: keeps ,live segment, strips tracking URL, does not mute
  mainMediaMode = 'csai';
  const cResp = await workerSelf.fetch('https://video-edge.ttvnw.net/v1/playlist/main1080.m3u8?_HLS_msn=101');
  const cTxt = await cResp.text();
  assert.equal(cResp.url, 'https://video-edge.ttvnw.net/v1/playlist/main1080.m3u8?_HLS_msn=101', 'LL-HLS Response.url preserved');
  assert.ok(cTxt.includes('https://cdn/seg101.ts'), 'CSAI keeps live segment intact');
  assert.ok(!cTxt.includes('ad.example/click'), 'CSAI strips tracking URL');
  assert.equal(primaryVideo.muted, false, 'CSAI does not mute live stream');

  // SSAI with clean backup: swaps to real backup live segments cleanly
  mainMediaMode = 'ssai';
  backupMode = 'clean';
  const sResp = await workerSelf.fetch('https://video-edge.ttvnw.net/v1/playlist/main1080.m3u8');
  const sTxt = await sResp.text();
  assert.ok(sTxt.includes('https://cdn/backup102.ts'), 'SSAI swaps cleanly to real backup segments');
  assert.equal(primaryVideo.muted, false, 'Clean backup swap keeps stream audible');

  // Universal SSAI (all backups also carry ads): clean mute-through, then restore after 2 clean polls
  backupMode = 'ssai';
  await workerSelf.fetch('https://video-edge.ttvnw.net/v1/playlist/main1080.m3u8');
  assert.equal(primaryVideo.muted, true, 'Universal SSAI silently mutes instead of corrupting MSE');
  assert.ok(primaryVideo.hasAttribute('data-slate-ad-break'), 'Marks data-slate-ad-break during universal SSAI');
  mainMediaMode = 'clean';
  await workerSelf.fetch('https://video-edge.ttvnw.net/v1/playlist/main1080.m3u8');
  assert.equal(primaryVideo.muted, true, 'Waits for 2 consecutive clean polls to avoid bounce');
  await workerSelf.fetch('https://video-edge.ttvnw.net/v1/playlist/main1080.m3u8');
  assert.equal(primaryVideo.muted, false, 'Restores exact pre-ad audio state cleanly');
  assert.ok(!primaryVideo.hasAttribute('data-slate-ad-break'), 'Clears data-slate-ad-break after break');

  // Standalone Twitch chat popouts/embeds must not install the IVS video shield
  for (const chatPath of ['/popout/streamer/chat', '/embed/streamer/chat']) {
    const chatCtx = {
      window: {
        location: { hostname: 'www.twitch.tv', pathname: chatPath, href: 'https://www.twitch.tv' + chatPath },
        frameElement: chatPath.startsWith('/embed/') ? {} : null,
        fetch: fakeWindowFetch, Blob: FakeBlob, Worker: FakeWorker
      },
      document: { location: { href: 'https://www.twitch.tv' + chatPath }, getElementById: () => null },
      URL: FakeURL, Blob: FakeBlob, Worker: FakeWorker
    };
    vm.runInNewContext(twSrc, chatCtx);
    assert.equal(chatCtx.window.__slateTwitchShieldInstalled, undefined, 'Twitch shield skips standalone chat path ' + chatPath);
  }

  // Memory optimizer must never detach React/Vue/Polymer live-chat DOM nodes (prevents Twitch chat unmount crashes)
  const memHeader = fs.readFileSync(path.join(__dirname, '../engine/memory_optimizer_js.h'), 'utf8');
  const memMatch = memHeader.match(/kMemoryOptimizerJs = R"JS\(([\s\S]*?)\)JS";/);
  assert.ok(memMatch, 'Memory optimizer source is present');
  const memSrc = memMatch[1];
  const memCodeOnly = memSrc.replace(/\/\/[^\n]*/g, '');
  assert.ok(!memCodeOnly.includes('.remove('), 'Memory optimizer must never call .remove() on framework-owned DOM');
  assert.ok(!memCodeOnly.includes('removeChild('), 'Memory optimizer must never call removeChild() on framework-owned DOM');
  assert.ok(!memCodeOnly.includes('chat-scrollable-area__message-container'), 'Memory optimizer must not touch Twitch chat DOM');
  assert.ok(!memCodeOnly.includes('MutationObserver'), 'Memory optimizer must not attach whole-body MutationObserver on live chat');
  new vm.Script(memSrc);
}

verifyTwitchHlsShield().then(() => {
  console.log('Streaming ad skip, live-stream protection, and Twitch HLS shield passed.');
}).catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
