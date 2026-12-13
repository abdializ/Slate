// File purpose: Contains the isolated main-frame script that reads page colors for Slate chrome.

#pragma once

// Runs only in the main frame's isolated WebKit content world. The page can
// change its own styles, but cannot send arbitrary colors to the native bridge.
// Slate note: Prefers authoritative <meta name="theme-color">, then a genuine fixed/sticky top
// header bar, then document.body / documentElement background. Parses hex/rgb/rgba in pure JS
// with zero GPU <canvas> allocation on 99%+ of pages, never samples scrolled content, and never
// polls on a timer.
inline constexpr char kPageThemeJs[] = R"JS((function() {
 if (window.__slateThemeObserver) return;
 window.__slateThemeObserver = true;
 var last = null;
 var timer = 0;
 var observing = false;
 var paused = false;
 var lazyContext = null;
 function hex(n) { return ('0' + (n & 255).toString(16)).slice(-2); }
 function parseFast(s) {
  s = s.trim().toLowerCase();
  if (!s || s === 'transparent' || s === 'none') return '';
  if (s.charCodeAt(0) === 35) { // '#'
   if (s.length === 4 && /^#[0-9a-f]{3}$/.test(s)) {
    return '#' + s[1]+s[1] + s[2]+s[2] + s[3]+s[3];
   }
   if (s.length === 7 && /^#[0-9a-f]{6}$/.test(s)) return s;
   if (s.length === 9 && /^#[0-9a-f]{8}$/.test(s)) {
    return parseInt(s.slice(7, 9), 16) < 217 ? '' : s.slice(0, 7);
   }
  }
  if (s.indexOf('rgb') === 0) {
   var m = /^rgba?\(\s*([0-9.]+)\s*[,\s]\s*([0-9.]+)\s*[,\s]\s*([0-9.]+)(?:\s*[,\/]\s*([0-9.]+%?))?\s*\)$/.exec(s);
   if (m) {
    if (m[4] !== undefined) {
     var a = m[4].indexOf('%') >= 0 ? parseFloat(m[4]) / 100 : parseFloat(m[4]);
     if (isNaN(a) || a < 0.85) return '';
    }
    return '#' + hex(Math.round(parseFloat(m[1]))) + hex(Math.round(parseFloat(m[2]))) + hex(Math.round(parseFloat(m[3])));
   }
  }
  return null;
 }
 function color(value) {
  if (!value) return '';
  var fast = parseFast(value);
  if (fast !== null) return fast;
  try {
   if (!lazyContext) {
    var canvas = document.createElement('canvas');
    canvas.width = canvas.height = 1;
    lazyContext = canvas.getContext('2d', { willReadFrequently: true }) || canvas.getContext('2d');
   }
   if (!lazyContext) return '';
   lazyContext.clearRect(0, 0, 1, 1);
   lazyContext.fillStyle = 'rgba(0, 0, 0, 0)';
   lazyContext.fillStyle = value;
   lazyContext.fillRect(0, 0, 1, 1);
   var pixel = lazyContext.getImageData(0, 0, 1, 1).data;
   if (pixel[3] < 217) return '';
   return '#' + hex(pixel[0]) + hex(pixel[1]) + hex(pixel[2]);
  } catch (e) { return ''; }
 }
 function background(element) {
  if (!element) return '';
  try { return color(getComputedStyle(element).backgroundColor); }
  catch (e) { return ''; }
 }
 function metadata() {
  var metas = document.querySelectorAll('meta[name="theme-color" i],meta[name="msapplication-navbutton-color" i]');
  for (var i = 0; i < metas.length; i++) {
   var media = metas[i].getAttribute('media');
   if (media && window.matchMedia && !window.matchMedia(media).matches) continue;
   var value = color(metas[i].getAttribute('content'));
   if (value) return value;
  }
  return '';
 }
 function fixedHeader() {
  if (!document.elementFromPoint || innerWidth < 100) return '';
  var el = document.elementFromPoint(Math.floor(innerWidth * 0.5), 4);
  for (var hops = 0; el && hops < 12; hops++, el = el.parentElement) {
   if (el === document.body || el === document.documentElement) break;
   var tag = el.tagName;
   if (tag === 'IMG' || tag === 'VIDEO' || tag === 'PICTURE' || tag === 'CANVAS' || tag === 'SVG') continue;
   var st;
   try { st = getComputedStyle(el); } catch (e) { continue; }
   if (st.position !== 'fixed' && st.position !== 'sticky') continue;
   if (!el.getBoundingClientRect) continue;
   var r = el.getBoundingClientRect();
   if (r.top > 6 || r.height < 28 || r.height > 110 || r.width < innerWidth * 0.75) continue;
   var value = color(st.backgroundColor);
   if (value) return value;
  }
  return '';
 }
 function current() {
  return metadata() || fixedHeader() || background(document.body) ||
   background(document.documentElement) ||
   (getComputedStyle(document.documentElement).colorScheme.indexOf('dark') >= 0 ? '#141416' : '#ffffff');
 }
 function report(force) {
  timer = 0;
  if (paused || document.hidden) return;
  try {
   var value = current();
   if (!force && value === last) return;
   last = value;
   window.webkit.messageHandlers.slateTheme.postMessage(value);
  } catch (e) {}
 }
 window.__slateReportTheme = function(force) {
  if (force) last = null;
  paused = false;
  report(true);
 };
 function schedule() {
  if (!paused && !document.hidden && !timer) timer = setTimeout(report, 50);
 }
 var observer = new MutationObserver(schedule);
 function resume(force) {
  if (paused || document.hidden) return;
  if (!observing) {
   observer.observe(document.documentElement, {
    attributes: true,
    attributeFilter: ['class', 'style', 'data-theme', 'data-color-scheme']
   });
   if (document.body && document.body !== document.documentElement) {
    observer.observe(document.body, {
     attributes: true,
     attributeFilter: ['class', 'style', 'data-theme', 'data-color-scheme']
    });
   }
   if (document.head) {
    observer.observe(document.head, {
     subtree: true, childList: true, attributes: true,
     attributeFilter: ['content', 'media']
    });
   }
   observing = true;
  }
  report(!!force);
 }
 function suspend() {
  observer.disconnect(); observing = false;
  if (timer) clearTimeout(timer);
  timer = 0;
 }
 resume(true);
 window.addEventListener('resize', schedule);
 window.addEventListener('popstate', function() { last = null; schedule(); });
 window.addEventListener('hashchange', schedule);
 document.addEventListener('visibilitychange', function() {
  if (document.hidden) suspend(); else resume(false);
 });
 window.addEventListener('pagehide', function() { paused = true; suspend(); });
 window.addEventListener('pageshow', function() { last = null; paused = false; resume(true); });
})();)JS";
