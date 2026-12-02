// File purpose: Serves the built-in slate://history page via WKURLSchemeHandler with live search,
// individual entry/search deletion, multi-select deletion, and time-range clearing.

#pragma once
#import <WebKit/WebKit.h>
#import <Foundation/Foundation.h>

namespace slate {

inline constexpr char kHistoryPageHtml[] = R"SLATE_HIST_HTML(<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>History</title>
<style>
  :root {
    --bg: #f8f7f5;
    --surface: #ffffff;
    --surface-hover: #f3f2ef;
    --surface-active: #ebe9e4;
    --border: rgba(0, 0, 0, 0.08);
    --border-strong: rgba(0, 0, 0, 0.14);
    --ink: #171717;
    --muted: #6e6e73;
    --subtle: #9a9aa0;
    --accent: #171717;
    --accent-ink: #ffffff;
    --danger: #d93025;
    --danger-bg: rgba(217, 48, 37, 0.10);
    --pill-bg: rgba(0, 0, 0, 0.05);
    --shadow: 0 12px 32px rgba(0, 0, 0, 0.08);
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #161618;
      --surface: #1e1e21;
      --surface-hover: #26262a;
      --surface-active: #2e2e33;
      --border: rgba(255, 255, 255, 0.09);
      --border-strong: rgba(255, 255, 255, 0.16);
      --ink: #ececef;
      --muted: #98989f;
      --subtle: #68686f;
      --accent: #ececef;
      --accent-ink: #161618;
      --danger: #ff5b52;
      --danger-bg: rgba(255, 91, 82, 0.14);
      --pill-bg: rgba(255, 255, 255, 0.07);
      --shadow: 0 16px 40px rgba(0, 0, 0, 0.45);
    }
  }
  * { box-sizing: border-box; }
  html, body {
    margin: 0; padding: 0;
    background: var(--bg);
    color: var(--ink);
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
    font-size: 13.5px;
    line-height: 1.4;
    -webkit-font-smoothing: antialiased;
  }
  .shell {
    max-width: 820px;
    margin: 0 auto;
    padding: 36px 24px 96px;
  }
  .top {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
    margin-bottom: 20px;
  }
  .title-wrap {
    display: flex;
    align-items: baseline;
    gap: 10px;
  }
  h1 {
    margin: 0;
    font-size: 24px;
    font-weight: 600;
    letter-spacing: -0.025em;
  }
  .count {
    font-size: 12.5px;
    color: var(--muted);
    font-variant-numeric: tabular-nums;
  }
  .controls {
    display: flex;
    align-items: center;
    gap: 10px;
    margin-bottom: 22px;
    flex-wrap: wrap;
  }
  .search-box {
    position: relative;
    flex: 1 1 260px;
  }
  .search-box svg {
    position: absolute;
    left: 12px;
    top: 50%;
    transform: translateY(-50%);
    width: 14px;
    height: 14px;
    color: var(--muted);
    pointer-events: none;
  }
  .search-box input {
    width: 100%;
    height: 36px;
    padding: 0 32px 0 34px;
    border-radius: 10px;
    border: 1px solid var(--border);
    background: var(--surface);
    color: var(--ink);
    font-size: 13.5px;
    outline: none;
    transition: border-color 0.14s ease;
  }
  .search-box input:focus {
    border-color: var(--border-strong);
  }
  .search-box input::placeholder { color: var(--subtle); }
  .search-clear {
    position: absolute;
    right: 8px;
    top: 50%;
    transform: translateY(-50%);
    width: 20px;
    height: 20px;
    border: 0;
    border-radius: 50%;
    background: var(--pill-bg);
    color: var(--muted);
    cursor: pointer;
    display: none;
    align-items: center;
    justify-content: center;
    font-size: 12px;
    padding: 0;
  }
  .search-clear.visible { display: flex; }
  .tabs {
    display: inline-flex;
    background: var(--pill-bg);
    padding: 3px;
    border-radius: 10px;
    gap: 2px;
  }
  .tab {
    border: 0;
    background: transparent;
    color: var(--muted);
    font-size: 12.5px;
    font-weight: 500;
    padding: 5px 11px;
    border-radius: 7px;
    cursor: pointer;
    transition: background 0.12s ease, color 0.12s ease;
  }
  .tab.active {
    background: var(--surface);
    color: var(--ink);
    box-shadow: 0 1px 2px rgba(0,0,0,0.08);
  }
  .clear-wrap {
    position: relative;
  }
  .btn {
    height: 34px;
    padding: 0 13px;
    border-radius: 9px;
    border: 1px solid var(--border);
    background: var(--surface);
    color: var(--ink);
    font-size: 12.5px;
    font-weight: 500;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    gap: 6px;
    transition: background 0.12s ease, border-color 0.12s ease;
  }
  .btn:hover { background: var(--surface-hover); border-color: var(--border-strong); }
  .btn-danger {
    color: var(--danger);
    border-color: transparent;
    background: var(--danger-bg);
  }
  .btn-danger:hover {
    background: var(--danger);
    color: #fff;
  }
  .clear-popover {
    position: absolute;
    right: 0;
    top: calc(100% + 8px);
    width: 248px;
    background: var(--surface);
    border: 1px solid var(--border-strong);
    border-radius: 13px;
    box-shadow: var(--shadow);
    padding: 12px;
    z-index: 40;
    display: none;
  }
  .clear-popover.open { display: block; }
  .clear-title {
    font-size: 12px;
    font-weight: 600;
    color: var(--muted);
    margin: 0 0 8px 2px;
  }
  .range-grid {
    display: flex;
    flex-direction: column;
    gap: 3px;
  }
  .range-btn {
    width: 100%;
    text-align: left;
    border: 0;
    background: transparent;
    color: var(--ink);
    font-size: 13px;
    padding: 7px 9px;
    border-radius: 8px;
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: space-between;
  }
  .range-btn:hover { background: var(--surface-hover); }
  .range-btn.all {
    color: var(--danger);
    font-weight: 500;
    margin-top: 4px;
    border-top: 1px solid var(--border);
    border-radius: 0 0 8px 8px;
    padding-top: 9px;
  }
  .range-btn.all:hover { background: var(--danger-bg); border-radius: 8px; }
  .group {
    margin-bottom: 24px;
  }
  .group-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 6px 8px;
  }
  .group-label {
    font-size: 12px;
    font-weight: 600;
    color: var(--muted);
    text-transform: uppercase;
    letter-spacing: 0.04em;
  }
  .card {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 13px;
    overflow: hidden;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 11px;
    padding: 9px 12px;
    border-bottom: 1px solid var(--border);
    cursor: pointer;
    transition: background 0.1s ease;
  }
  .row:last-child { border-bottom: 0; }
  .row:hover { background: var(--surface-hover); }
  .row.selected { background: var(--surface-active); }
  .row-check {
    width: 16px;
    height: 16px;
    accent-color: var(--ink);
    opacity: 0;
    cursor: pointer;
    flex-shrink: 0;
    transition: opacity 0.1s ease;
  }
  .row:hover .row-check, .row.selected .row-check, body.selecting .row-check {
    opacity: 1;
  }
  .row-icon {
    width: 24px;
    height: 24px;
    border-radius: 7px;
    background: var(--pill-bg);
    color: var(--muted);
    display: flex;
    align-items: center;
    justify-content: center;
    font-size: 11.5px;
    font-weight: 600;
    flex-shrink: 0;
    text-transform: uppercase;
  }
  .row-icon.search-icon svg {
    width: 13px;
    height: 13px;
  }
  .row-body {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 1px;
  }
  .row-title-line {
    display: flex;
    align-items: center;
    gap: 7px;
    min-width: 0;
  }
  .row-title {
    font-size: 13.5px;
    font-weight: 500;
    color: var(--ink);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .search-tag {
    font-size: 10.5px;
    font-weight: 500;
    color: var(--muted);
    background: var(--pill-bg);
    padding: 1px 6px;
    border-radius: 5px;
    flex-shrink: 0;
  }
  .row-url {
    font-size: 12px;
    color: var(--muted);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .row-time {
    font-size: 11.5px;
    color: var(--subtle);
    font-variant-numeric: tabular-nums;
    flex-shrink: 0;
    margin-left: 6px;
  }
  .row-del {
    width: 26px;
    height: 26px;
    border: 0;
    border-radius: 7px;
    background: transparent;
    color: var(--muted);
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: center;
    opacity: 0;
    flex-shrink: 0;
    transition: opacity 0.1s ease, background 0.1s ease, color 0.1s ease;
  }
  .row:hover .row-del, .row-del:focus { opacity: 1; }
  .row-del:hover { background: var(--danger-bg); color: var(--danger); }
  .empty {
    text-align: center;
    padding: 64px 20px;
    color: var(--muted);
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 13px;
  }
  .empty strong {
    display: block;
    color: var(--ink);
    font-size: 15px;
    margin-bottom: 4px;
  }
  .bulk-bar {
    position: fixed;
    left: 50%;
    bottom: 24px;
    transform: translateX(-50%) translateY(90px);
    background: var(--surface);
    border: 1px solid var(--border-strong);
    border-radius: 14px;
    box-shadow: var(--shadow);
    padding: 8px 12px;
    display: flex;
    align-items: center;
    gap: 10px;
    z-index: 50;
    transition: transform 0.18s cubic-bezier(0.22, 1, 0.36, 1);
  }
  .bulk-bar.visible { transform: translateX(-50%) translateY(0); }
  .bulk-count {
    font-size: 13px;
    font-weight: 500;
    padding: 0 4px;
  }
  .toast {
    position: fixed;
    left: 50%;
    bottom: 24px;
    transform: translateX(-50%) translateY(80px);
    background: var(--accent);
    color: var(--accent-ink);
    font-size: 12.5px;
    font-weight: 500;
    padding: 8px 14px;
    border-radius: 10px;
    box-shadow: var(--shadow);
    z-index: 60;
    pointer-events: none;
    transition: transform 0.16s ease, opacity 0.16s ease;
    opacity: 0;
  }
  .toast.show { transform: translateX(-50%) translateY(0); opacity: 1; }
</style>
</head>
<body>
  <div class="shell">
    <div class="top">
      <div class="title-wrap">
        <h1>History</h1>
        <span id="count" class="count"></span>
      </div>
      <div class="clear-wrap">
        <button id="clearToggle" class="btn" type="button">
          <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/><path d="M10 11v6"/><path d="M14 11v6"/></svg>
          Clear History…
        </button>
        <div id="clearPopover" class="clear-popover" role="menu">
          <div class="clear-title">Delete history from</div>
          <div class="range-grid">
            <button class="range-btn" data-range="3600" data-label="Last hour"><span>Last hour</span></button>
            <button class="range-btn" data-range="7200" data-label="Last 2 hours"><span>Last 2 hours</span></button>
            <button class="range-btn" data-range="14400" data-label="Last 4 hours"><span>Last 4 hours</span></button>
            <button class="range-btn" data-range="86400" data-label="Last 24 hours"><span>Last 24 hours</span></button>
            <button class="range-btn" data-range="604800" data-label="Last 7 days"><span>Last 7 days (1 week)</span></button>
            <button class="range-btn" data-range="1209600" data-label="Last 2 weeks"><span>Last 2 weeks</span></button>
            <button class="range-btn" data-range="2419200" data-label="Last 4 weeks"><span>Last 4 weeks</span></button>
            <button class="range-btn all" data-range="all" data-label="All time"><span>All time</span></button>
          </div>
        </div>
      </div>
    </div>

    <div class="controls">
      <div class="search-box">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg>
        <input id="search" type="text" placeholder="Search history or past searches…" autocomplete="off" spellcheck="false">
        <button id="searchClear" class="search-clear" type="button" aria-label="Clear search">×</button>
      </div>
      <div class="tabs" role="tablist">
        <button class="tab active" data-filter="all" type="button">All</button>
        <button class="tab" data-filter="searches" type="button">Searches</button>
        <button class="tab" data-filter="sites" type="button">Sites</button>
      </div>
    </div>

    <div id="list"></div>
  </div>

  <div id="bulkBar" class="bulk-bar">
    <span id="bulkCount" class="bulk-count"></span>
    <button id="bulkDelete" class="btn btn-danger" type="button">Delete selected</button>
    <button id="bulkCancel" class="btn" type="button">Cancel</button>
  </div>
  <div id="toast" class="toast"></div>

<script>
(function() {
  'use strict';
  let allRecords = [];
  let filterMode = 'all';
  let query = '';
  const selected = new Set();
  let toastTimer = 0;

  const listEl = document.getElementById('list');
  const countEl = document.getElementById('count');
  const searchEl = document.getElementById('search');
  const searchClearEl = document.getElementById('searchClear');
  const clearToggleEl = document.getElementById('clearToggle');
  const clearPopoverEl = document.getElementById('clearPopover');
  const bulkBarEl = document.getElementById('bulkBar');
  const bulkCountEl = document.getElementById('bulkCount');
  const toastEl = document.getElementById('toast');

  function showToast(msg) {
    toastEl.textContent = msg;
    toastEl.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toastEl.classList.remove('show'), 2200);
  }

  function post(payload) {
    try {
      window.webkit.messageHandlers.slateHistory.postMessage(payload);
    } catch (e) {}
  }

  function groupLabel(tsMs) {
    if (!tsMs || tsMs <= 0) return 'Older';
    const now = new Date();
    const d = new Date(tsMs);
    const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    const dayMs = 86400000;
    if (tsMs >= startOfToday) return 'Today';
    if (tsMs >= startOfToday - dayMs) return 'Yesterday';
    if (tsMs >= startOfToday - 6 * dayMs) return 'Earlier This Week';
    if (tsMs >= startOfToday - 30 * dayMs) return 'This Month';
    return d.toLocaleDateString(undefined, { month: 'long', year: 'numeric' });
  }

  function formatTime(tsMs) {
    if (!tsMs || tsMs <= 0) return '';
    const d = new Date(tsMs);
    const now = new Date();
    const startOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    if (tsMs >= startOfToday) {
      return d.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
    }
    return d.toLocaleDateString(undefined, { month: 'short', day: 'numeric' }) + ' · ' +
           d.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
  }

  function syncBulkBar() {
    const n = selected.size;
    document.body.classList.toggle('selecting', n > 0);
    bulkBarEl.classList.toggle('visible', n > 0);
    bulkCountEl.textContent = n === 1 ? '1 item selected' : n + ' items selected';
  }

  function filteredRecords() {
    const q = query.trim().toLowerCase();
    return allRecords.filter(item => {
      if (filterMode === 'searches' && !item.isSearch) return false;
      if (filterMode === 'sites' && item.isSearch) return false;
      if (!q) return true;
      return (item.title || '').toLowerCase().includes(q) ||
             (item.url || '').toLowerCase().includes(q) ||
             (item.key || '').toLowerCase().includes(q) ||
             (item.searchQuery || '').toLowerCase().includes(q);
    });
  }

  function render() {
    const items = filteredRecords();
    countEl.textContent = items.length === 1 ? '1 item' : items.length + ' items';
    listEl.innerHTML = '';

    if (!items.length) {
      const empty = document.createElement('div');
      empty.className = 'empty';
      empty.innerHTML = allRecords.length
        ? '<strong>No matching history</strong>Try a different search term or filter.'
        : '<strong>No browsing history yet</strong>Pages and searches you visit in this Space will appear here.';
      listEl.appendChild(empty);
      syncBulkBar();
      return;
    }

    const groups = new Map();
    for (const item of items) {
      const label = groupLabel(item.timestampMs);
      if (!groups.has(label)) groups.set(label, []);
      groups.get(label).push(item);
    }

    for (const [label, rows] of groups) {
      const section = document.createElement('div');
      section.className = 'group';

      const head = document.createElement('div');
      head.className = 'group-head';
      const lbl = document.createElement('span');
      lbl.className = 'group-label';
      lbl.textContent = label;
      head.appendChild(lbl);
      section.appendChild(head);

      const card = document.createElement('div');
      card.className = 'card';

      for (const item of rows) {
        const row = document.createElement('div');
        row.className = 'row' + (selected.has(item.url) ? ' selected' : '');

        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.className = 'row-check';
        cb.checked = selected.has(item.url);
        cb.addEventListener('click', e => {
          e.stopPropagation();
          if (cb.checked) selected.add(item.url);
          else selected.delete(item.url);
          row.classList.toggle('selected', cb.checked);
          syncBulkBar();
        });
        row.appendChild(cb);

        const icon = document.createElement('div');
        icon.className = 'row-icon' + (item.isSearch ? ' search-icon' : '');
        if (item.isSearch) {
          icon.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="7"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg>';
        } else {
          const ch = (item.host || item.key || '?').replace(/^www\./, '')[0] || '?';
          icon.textContent = ch.toUpperCase();
        }
        row.appendChild(icon);

        const body = document.createElement('div');
        body.className = 'row-body';

        const titleLine = document.createElement('div');
        titleLine.className = 'row-title-line';
        const title = document.createElement('span');
        title.className = 'row-title';
        title.textContent = item.isSearch && item.searchQuery
          ? item.searchQuery
          : (item.title || item.key || item.url);
        titleLine.appendChild(title);

        if (item.isSearch) {
          const tag = document.createElement('span');
          tag.className = 'search-tag';
          tag.textContent = 'Search';
          titleLine.appendChild(tag);
        }
        body.appendChild(titleLine);

        const sub = document.createElement('div');
        sub.className = 'row-url';
        sub.textContent = item.key || item.url;
        body.appendChild(sub);
        row.appendChild(body);

        const time = document.createElement('span');
        time.className = 'row-time';
        time.textContent = formatTime(item.timestampMs);
        row.appendChild(time);

        const del = document.createElement('button');
        del.className = 'row-del';
        del.type = 'button';
        del.title = 'Delete from history';
        del.setAttribute('aria-label', 'Delete from history');
        del.innerHTML = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg>';
        del.addEventListener('click', e => {
          e.stopPropagation();
          selected.delete(item.url);
          allRecords = allRecords.filter(r => r.url !== item.url);
          post({ op: 'deleteOne', url: item.url });
          render();
          showToast(item.isSearch ? 'Search removed' : 'Removed from history');
        });
        row.appendChild(del);

        row.addEventListener('click', e => {
          if (selected.size > 0 && !e.metaKey && !e.ctrlKey) {
            if (selected.has(item.url)) selected.delete(item.url);
            else selected.add(item.url);
            render();
            return;
          }
          post({ op: 'open', url: item.url, newTab: !!(e.metaKey || e.ctrlKey || e.shiftKey) });
        });

        card.appendChild(row);
      }

      section.appendChild(card);
      listEl.appendChild(section);
    }

    syncBulkBar();
  }

  window.__slateHistoryReceive = function(records) {
    allRecords = Array.isArray(records) ? records : [];
    const existing = new Set(allRecords.map(r => r.url));
    for (const u of Array.from(selected)) {
      if (!existing.has(u)) selected.delete(u);
    }
    render();
  };

  searchEl.addEventListener('input', () => {
    query = searchEl.value;
    searchClearEl.classList.toggle('visible', query.length > 0);
    render();
  });
  searchClearEl.addEventListener('click', () => {
    query = '';
    searchEl.value = '';
    searchClearEl.classList.remove('visible');
    searchEl.focus();
    render();
  });

  document.querySelectorAll('.tab').forEach(btn => {
    btn.addEventListener('click', () => {
      document.querySelectorAll('.tab').forEach(b => b.classList.remove('active'));
      btn.classList.add('active');
      filterMode = btn.dataset.filter || 'all';
      render();
    });
  });

  clearToggleEl.addEventListener('click', e => {
    e.stopPropagation();
    clearPopoverEl.classList.toggle('open');
  });
  document.addEventListener('click', e => {
    if (!clearPopoverEl.contains(e.target) && e.target !== clearToggleEl) {
      clearPopoverEl.classList.remove('open');
    }
  });

  document.querySelectorAll('.range-btn').forEach(btn => {
    btn.addEventListener('click', () => {
      const range = btn.dataset.range;
      const label = btn.dataset.label || range;
      clearPopoverEl.classList.remove('open');
      if (range === 'all') {
        if (!window.confirm('Clear all browsing history in this Space?')) return;
        selected.clear();
        post({ op: 'deleteRange', range: 'all' });
        showToast('Cleared all history');
      } else {
        const seconds = Number(range);
        post({ op: 'deleteRange', seconds });
        showToast('Cleared history from ' + label.toLowerCase());
      }
    });
  });

  document.getElementById('bulkDelete').addEventListener('click', () => {
    const urls = Array.from(selected);
    if (!urls.length) return;
    selected.clear();
    allRecords = allRecords.filter(r => !urls.includes(r.url));
    post({ op: 'deleteBatch', urls });
    render();
    showToast('Deleted ' + urls.length + (urls.length === 1 ? ' item' : ' items'));
  });
  document.getElementById('bulkCancel').addEventListener('click', () => {
    selected.clear();
    render();
  });

  document.addEventListener('keydown', e => {
    if (e.key === '/' && document.activeElement !== searchEl && !e.metaKey && !e.ctrlKey) {
      e.preventDefault();
      searchEl.focus();
    } else if (e.key === 'Escape') {
      clearPopoverEl.classList.remove('open');
      if (selected.size > 0) { selected.clear(); render(); }
    }
  });

  post({ op: 'list' });
})();
</script>
</body>
</html>
)SLATE_HIST_HTML";

} // namespace slate

@interface SlateInternalSchemeHandler : NSObject <WKURLSchemeHandler>
@end

@implementation SlateInternalSchemeHandler
- (void)webView:(WKWebView*)webView startURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
  NSURL* url = urlSchemeTask.request.URL;
  NSString* host = url.host.lowercaseString ?: @"";
  NSData* body = nil;
  if ([host isEqualToString:@"history"]) {
    body = [NSData dataWithBytes:slate::kHistoryPageHtml length:sizeof(slate::kHistoryPageHtml) - 1];
  } else {
    NSString* fallback = @"<!doctype html><meta charset=utf-8><title>Slate</title><body style='font-family:-apple-system;padding:40px'>Page not found</body>";
    body = [fallback dataUsingEncoding:NSUTF8StringEncoding];
  }
  NSURLResponse* response = [[NSURLResponse alloc] initWithURL:url
                                                      MIMEType:@"text/html"
                                         expectedContentLength:(NSInteger)body.length
                                              textEncodingName:@"utf-8"];
  [urlSchemeTask didReceiveResponse:response];
  [urlSchemeTask didReceiveData:body];
  [urlSchemeTask didFinish];
}
- (void)webView:(WKWebView*)webView stopURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
  (void)webView; (void)urlSchemeTask;
}
@end
