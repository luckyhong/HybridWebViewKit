/*
 * Shared helpers of the HybridWebDemo pages: a console that shows results on the page, bridge calls
 * that log their outcome, and the bridge status pill. Plain ES2017, no dependencies.
 */
(function () {
  'use strict';

  const MAX_ENTRIES = 60;
  const MAX_TEXT = 700;
  const TAGS = {
    ok: ['OK', 'green'],
    error: ['Error', 'red'],
    event: ['Event', 'blue'],
    info: ['Info', ''],
  };

  let entries = null;
  let consoleSection = null;

  function installConsole() {
    if (consoleSection || document.body.dataset.console === 'off') return;
    consoleSection = document.createElement('section');
    consoleSection.className = 'console empty';
    consoleSection.setAttribute('aria-label', 'Console');
    consoleSection.innerHTML =
      '<div class="console-head"><span>Console</span><button type="button">Clear</button></div>' +
      '<div class="console-entries" aria-live="polite"></div>' +
      '<p class="console-empty">Results of your actions appear here.</p>';
    entries = consoleSection.querySelector('.console-entries');
    consoleSection.querySelector('button').addEventListener('click', () => {
      entries.textContent = '';
      consoleSection.classList.add('empty');
    });
    (document.querySelector('main') || document.body).appendChild(consoleSection);
  }

  function timestamp() {
    const now = new Date();
    const pad = (value, length) => String(value).padStart(length, '0');
    return `${pad(now.getHours(), 2)}:${pad(now.getMinutes(), 2)}:${pad(now.getSeconds(), 2)}.${pad(now.getMilliseconds(), 3)}`;
  }

  function format(value) {
    if (value === undefined) return '';
    let text;
    if (typeof value === 'string') {
      text = value;
    } else {
      try {
        text = JSON.stringify(value, (key, item) => (typeof item === 'string' && item.length > 120 && item.startsWith('data:'))
          ? `${item.slice(0, 48)}… (${item.length} characters)`
          : item, 2);
      } catch (error) {
        text = String(value);
      }
    }
    return text.length > MAX_TEXT ? `${text.slice(0, MAX_TEXT)}…` : text;
  }

  /** Adds an entry to the console. `kind` is ok, error, event or info. */
  function log(kind, title, value) {
    installConsole();
    if (!entries) return;
    const [tagText, tagColor] = TAGS[kind] || TAGS.info;
    const entry = document.createElement('div');
    entry.className = `entry ${kind}`;
    const head = document.createElement('div');
    head.className = 'entry-head';
    const tag = document.createElement('span');
    tag.className = `badge ${tagColor}`;
    tag.textContent = tagText;
    const name = document.createElement('code');
    name.textContent = title;
    const time = document.createElement('time');
    time.textContent = timestamp();
    head.append(tag, name, time);
    entry.appendChild(head);
    const text = format(value);
    if (text) {
      const body = document.createElement('pre');
      body.textContent = text;
      entry.appendChild(body);
    }
    entries.prepend(entry);
    while (entries.children.length > MAX_ENTRIES) entries.lastElementChild.remove();
    entries.scrollTop = 0;
    consoleSection.classList.remove('empty');
  }

  /** Calls a bridge method, logs the result or the error, and returns the result (or undefined). */
  async function call(method, params, options) {
    if (!window.HybridWeb || !window.HybridWeb.isAvailable) {
      log('error', method, 'The bridge is not available on this page.');
      return undefined;
    }
    const started = performance.now();
    try {
      const result = await window.HybridWeb.call(method, params, options);
      log('ok', `${method} · ${Math.round(performance.now() - started)} ms`, result === undefined ? null : result);
      return result;
    } catch (error) {
      log('error', method, { code: error.code, message: error.message });
      return undefined;
    }
  }

  /** Waits for the handshake and updates the `#bridge-status` pill. Returns the handshake info or null. */
  async function connect() {
    const status = document.getElementById('bridge-status');
    const show = (text, state) => {
      if (!status) return;
      status.textContent = text;
      status.className = `status ${state}`;
    };
    if (!window.HybridWeb || !window.HybridWeb.isAvailable) {
      show('Bridge unavailable', 'error');
      return null;
    }
    try {
      const info = await window.HybridWeb.ready();
      const count = (number, noun) => `${number} ${noun}${number === 1 ? '' : 's'}`;
      show(`Bridge ${info.version} · ${count(info.methods.length, 'method')} · ${count(info.events.length, 'event')}`, 'ok');
      return info;
    } catch (error) {
      show(`Handshake failed: ${error.code}`, 'error');
      return null;
    }
  }

  /** Makes every `[data-call]` element call its method with the JSON in `data-params`. */
  function bindCalls(root) {
    (root || document).querySelectorAll('[data-call]').forEach((element) => {
      element.addEventListener('click', (event) => {
        event.preventDefault();
        const params = element.dataset.params ? JSON.parse(element.dataset.params) : undefined;
        call(element.dataset.call, params);
      });
    });
  }

  /** Logs every occurrence of a bridge event. */
  function listen(name, handler) {
    if (!window.HybridWeb || !window.HybridWeb.isAvailable) return () => {};
    return window.HybridWeb.on(name, (data) => {
      log('event', name, data);
      if (handler) handler(data);
    });
  }

  window.Demo = {
    log,
    info: (title, value) => log('info', title, value),
    call,
    connect,
    bindCalls,
    listen,
  };

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', installConsole);
  } else {
    installConsole();
  }
})();
