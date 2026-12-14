/**
 * HybridWeb JavaScript SDK.
 *
 * Injected by HybridWebViewKit into documents of trusted origins at document start, before any page
 * script runs. Pages can also bundle this file themselves; outside the app `HybridWeb.isAvailable` is
 * `false` and every call rejects with the `unsupported` code.
 *
 * Wire protocol 1.x: every message is JSON text posted to `webkit.messageHandlers.hybridWebBridge`,
 * whose promise resolves with the native reply as JSON text. Events arrive through
 * `window.__hybridWebBridgeReceive`.
 *
 * Plain ES2017 without dependencies, so the shipped file needs no compiler. Types: `types/hybridweb.d.ts`.
 */
(function (global) {
  'use strict';

  /** @type {{ handshakeTimeout?: number, callTimeout?: number }} */
  var options = /*@HYBRIDWEB_OPTIONS@*/{};

  var SDK_VERSION = '1.1.0';
  var PROTOCOL_VERSIONS = ['1.0'];
  var HANDLER_NAME = 'hybridWebBridge';
  var RECEIVER_NAME = '__hybridWebBridgeReceive';
  var METHOD_PATTERN = /^[a-z][A-Za-z0-9]{0,31}\.[a-z][A-Za-z0-9]{0,63}$/;

  // A second copy (for example the page's own bundle next to the injected one) keeps the first.
  if (global.HybridWeb && global.HybridWeb.sdkVersion) {
    return;
  }

  /** Milliseconds from options, or the fallback when missing or not positive. */
  function positive(value, fallback) {
    return typeof value === 'number' && value > 0 ? value : fallback;
  }

  var HANDSHAKE_TIMEOUT = positive(options.handshakeTimeout, 10000);
  var CALL_TIMEOUT = positive(options.callTimeout, 35000);

  /**
   * A failed bridge call. Branch on `code`; `message` is for developers.
   */
  class HybridWebError extends Error {
    /**
     * @param {string} code Stable error code, for example `not_authorized`.
     * @param {string} [message]
     * @param {unknown} [details]
     */
    constructor(code, message, details) {
      super(message || code);
      this.name = 'HybridWebError';
      this.code = code;
      if (details !== undefined) {
        this.details = details;
      }
    }
  }

  var handlers = global.webkit && global.webkit.messageHandlers;
  var transport = handlers && handlers[HANDLER_NAME];
  var isAvailable = !!transport && typeof transport.postMessage === 'function';

  var nextId = 0;
  /** @type {Promise<object> | null} */
  var handshake = null;
  /** @type {{ version: string, methods: Set<string>, events: Set<string> } | null} */
  var session = null;
  /** @type {Map<string, Set<Function>>} */
  var listeners = new Map();

  function newId(prefix) {
    nextId += 1;
    return prefix + nextId;
  }

  /** Rejects with `code` when `promise` does not settle within `ms`. */
  function withTimeout(promise, ms, code) {
    return new Promise(function (resolve, reject) {
      var timer = setTimeout(function () {
        reject(new HybridWebError(code, 'No answer within ' + ms + ' ms'));
      }, ms);
      promise.then(
        function (value) { clearTimeout(timer); resolve(value); },
        function (error) { clearTimeout(timer); reject(error); }
      );
    });
  }

  /** Turns a native reply into the result or a HybridWebError. */
  function parseReply(text) {
    var reply;
    try {
      reply = typeof text === 'string' ? JSON.parse(text) : null;
    } catch (error) {
      reply = null;
    }
    if (!reply || typeof reply !== 'object') {
      throw new HybridWebError('internal_error', 'Malformed reply');
    }
    if (reply.ok === true) {
      return reply.result === undefined ? null : reply.result;
    }
    var error = reply.error && typeof reply.error === 'object' ? reply.error : {};
    throw new HybridWebError(
      typeof error.code === 'string' ? error.code : 'internal_error',
      typeof error.message === 'string' ? error.message : '',
      error.details
    );
  }

  /** Posts a message object and resolves with the parsed reply. */
  function post(message) {
    var text;
    try {
      text = JSON.stringify(message);
    } catch (error) {
      return Promise.reject(new HybridWebError('invalid_params', 'Parameters are not JSON-serializable'));
    }
    var sent;
    try {
      sent = transport.postMessage(text);
    } catch (error) {
      return Promise.reject(new HybridWebError('unsupported', 'Bridge transport unavailable'));
    }
    return Promise.resolve(sent).then(parseReply);
  }

  function describe() {
    return {
      version: session.version,
      methods: Array.from(session.methods).sort(),
      events: Array.from(session.events).sort()
    };
  }

  /** Forgets the handshake, for example after the app reported it lost it. */
  function resetHandshake() {
    handshake = null;
    session = null;
  }

  /**
   * Completes the handshake once and resolves with what this frame may use.
   * @returns {Promise<{ version: string, methods: string[], events: string[] }>}
   */
  function ready() {
    if (!isAvailable) {
      return Promise.reject(new HybridWebError('unsupported', 'Not running inside the app'));
    }
    if (!handshake) {
      var message = { type: 'handshake', id: newId('h'), versions: PROTOCOL_VERSIONS, sdkVersion: SDK_VERSION };
      var attempt = withTimeout(post(message), HANDSHAKE_TIMEOUT, 'timeout').then(
        function (result) {
          if (handshake !== attempt) {
            return ready();
          }
          var value = result && typeof result === 'object' ? result : {};
          session = {
            version: String(value.version || ''),
            methods: new Set(Array.isArray(value.methods) ? value.methods : []),
            events: new Set(Array.isArray(value.events) ? value.events : [])
          };
          return describe();
        },
        function (error) {
          // Allow a later call to try again, for example after a transient timeout.
          if (handshake === attempt) {
            resetHandshake();
          }
          throw error;
        }
      );
      handshake = attempt;
    }
    return handshake;
  }

  function request(method, params, timeout) {
    var message = { type: 'request', id: newId('r'), method: method };
    if (params !== undefined) {
      message.params = params;
    }
    return withTimeout(post(message), timeout, 'timeout');
  }

  /**
   * Calls a native method.
   * @param {string} method `namespace.method`, for example `share.open`.
   * @param {unknown} [params] JSON-serializable parameters.
   * @param {{ timeout?: number }} [callOptions] Milliseconds before the call fails with `timeout`.
   * @returns {Promise<unknown>}
   */
  function call(method, params, callOptions) {
    if (typeof method !== 'string' || !METHOD_PATTERN.test(method)) {
      return Promise.reject(new HybridWebError('invalid_params', 'Invalid method name'));
    }
    var timeout = positive(callOptions && callOptions.timeout, CALL_TIMEOUT);
    return ready().then(function () {
      return request(method, params, timeout).catch(function (error) {
        // The app forgets handshakes when the document changes; a page restored from the
        // back-forward cache or racing its own commit shakes hands again and retries once.
        if (!(error instanceof HybridWebError) || error.code !== 'handshake_required') {
          throw error;
        }
        resetHandshake();
        return ready().then(function () {
          return request(method, params, timeout);
        });
      });
    });
  }

  /**
   * Whether the app offers `method` to this frame. `false` until `ready()` resolved.
   * @param {string} method
   */
  function has(method) {
    return !!session && session.methods.has(method);
  }

  /**
   * Subscribes to an event, for example `app.visibility`.
   * @param {string} event
   * @param {(data: unknown) => void} listener
   * @returns {() => void} Unsubscribes.
   */
  function on(event, listener) {
    if (typeof event !== 'string' || typeof listener !== 'function') {
      throw new TypeError('on(event, listener) expects a string and a function');
    }
    var set = listeners.get(event);
    if (!set) {
      set = new Set();
      listeners.set(event, set);
    }
    set.add(listener);
    return function () { off(event, listener); };
  }

  /**
   * Removes a listener added with `on`.
   * @param {string} event
   * @param {(data: unknown) => void} listener
   */
  function off(event, listener) {
    var set = listeners.get(event);
    if (set) {
      set.delete(listener);
      if (set.size === 0) {
        listeners.delete(event);
      }
    }
  }

  /** Called by the app with an event message. Events the handshake did not grant are dropped. */
  function receive(text) {
    var message;
    try {
      message = JSON.parse(text);
    } catch (error) {
      return;
    }
    if (!session || !message || message.type !== 'event' || typeof message.name !== 'string') {
      return;
    }
    if (!session.events.has(message.name)) {
      return;
    }
    var set = listeners.get(message.name);
    if (!set) {
      return;
    }
    var data = message.data === undefined ? null : message.data;
    Array.from(set).forEach(function (listener) {
      try {
        listener(data);
      } catch (error) {
        // One failing listener must not stop the others; surface it asynchronously.
        setTimeout(function () { throw error; }, 0);
      }
    });
  }

  var api = Object.freeze({
    sdkVersion: SDK_VERSION,
    isAvailable: isAvailable,
    ready: ready,
    call: call,
    has: has,
    on: on,
    off: off,
    HybridWebError: HybridWebError
  });

  Object.defineProperty(global, 'HybridWeb', { value: api, enumerable: false, writable: false, configurable: false });

  if (isAvailable) {
    Object.defineProperty(global, RECEIVER_NAME, {
      value: receive,
      enumerable: false,
      writable: false,
      configurable: false
    });
    if (typeof global.addEventListener === 'function') {
      global.addEventListener('pageshow', function (event) {
        if (event && event.persisted) {
          resetHandshake();
          ready().catch(function () {});
        }
      });
    }
    // Shake hands early so events reach listeners registered by the page right away.
    ready().catch(function () {});
  }
})(typeof window !== 'undefined' ? window : globalThis);
