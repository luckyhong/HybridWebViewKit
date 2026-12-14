/**
 * HybridWeb browser mock.
 *
 * Fakes the native side of the HybridWeb bridge so pages that use the HybridWeb JavaScript SDK can be
 * developed in a desktop browser. Only the transport is faked (`webkit.messageHandlers.hybridWebBridge`);
 * the real SDK runs on top of it, so handshake, retries and event filtering behave as in the app.
 *
 * Loading this file only defines `HybridWebMock`; nothing happens until `HybridWebMock.install()` runs,
 * and it must run before the SDK is loaded because the SDK detects its transport once at load time.
 * `install()` refuses to do anything inside any WKWebView and on non-development hosts.
 *
 * Plain ES2017 without dependencies. Types: `types/hybridweb-mock.d.ts`.
 */
(function (global) {
  'use strict';

  var HANDLER_NAME = 'hybridWebBridge';
  var RECEIVER_NAME = '__hybridWebBridgeReceive';
  var DEFAULT_VERSION = '1.0';
  var DEFAULT_REQUEST_TIMEOUT = 30000;
  var DEFAULT_MAX_MESSAGE_BYTES = 1048576;

  /** Details of errors created with `HybridWebMock.error`, keyed by the Error object. */
  var mockErrors = new WeakMap();

  /** Set once a transport is installed in this global environment. */
  var active = false;

  function log(level, text, extra) {
    var sink = typeof console !== 'undefined' ? console : null;
    if (sink && typeof sink[level] === 'function') {
      if (extra === undefined) {
        sink[level](text);
      } else {
        sink[level](text, extra);
      }
    }
  }

  /** Creates the error a handler throws to answer with a specific failure. */
  function error(code, message, details) {
    var failure = new Error(message || code);
    failure.name = 'HybridWebMockError';
    mockErrors.set(failure, { code: String(code), message: message || '', details: details });
    return failure;
  }

  /** Parses `major.minor`; `null` for anything else. */
  function parseVersion(text) {
    var match = /^(\d+)\.(\d+)$/.exec(String(text));
    return match ? { major: Number(match[1]), minor: Number(match[2]) } : null;
  }

  /** The highest common major version with the smaller highest minor, or `null` (as native does). */
  function negotiate(native, pageTexts) {
    var page = (Array.isArray(pageTexts) ? pageTexts : []).map(parseVersion).filter(Boolean);
    var common = page.filter(function (version) { return version.major === native.major; });
    if (common.length === 0) {
      return null;
    }
    var pageMinor = Math.max.apply(null, common.map(function (version) { return version.minor; }));
    return native.major + '.' + Math.min(native.minor, pageMinor);
  }

  /** Whether `hostname` counts as a development host. */
  function isDevelopmentHost(hostname) {
    var host = String(hostname || '').toLowerCase();
    return host === 'localhost' || host === '127.0.0.1' || host === '[::1]' || host === '::1' ||
      host.endsWith('.localhost') || host.endsWith('.test');
  }

  /** The reply text for a failure; mirrors the native envelope. */
  function failureReply(id, code, message, details) {
    var body = { code: code, message: message || '' };
    if (details !== undefined) {
      body.details = details;
    }
    return JSON.stringify({ id: id, ok: false, error: body });
  }

  function successReply(id, resultText) {
    // `resultText` is already JSON, so splice it in instead of encoding twice.
    return '{"id":' + JSON.stringify(id) + ',"ok":true,"result":' + resultText + '}';
  }

  /** Number of UTF-8 bytes of `text`. */
  function utf8Length(text) {
    var bytes = 0;
    for (var index = 0; index < text.length; index++) {
      var code = text.charCodeAt(index);
      if (code < 0x80) {
        bytes += 1;
      } else if (code < 0x800) {
        bytes += 2;
      } else if (code >= 0xD800 && code <= 0xDBFF && index + 1 < text.length &&
        text.charCodeAt(index + 1) >= 0xDC00 && text.charCodeAt(index + 1) <= 0xDFFF) {
        bytes += 4;
        index++;
      } else {
        bytes += 3;
      }
    }
    return bytes;
  }

  /** Reads a non-negative finite number option; throws for anything else. */
  function numberOption(name, value, fallback, minimum) {
    if (value === undefined) {
      return fallback;
    }
    if (typeof value !== 'number' || !isFinite(value) || value < minimum) {
      throw new TypeError('HybridWebMock: ' + name + ' must be a number of at least ' + minimum);
    }
    return value;
  }

  /** A controller for an environment where nothing was installed. */
  function inactiveController() {
    var controller = {
      installed: false,
      handle: function () { return controller; },
      fail: function () { return controller; },
      deny: function () { return controller; },
      emit: function () { return false; },
      simulateNavigation: function () {},
      calls: [],
      clearCalls: function () {}
    };
    return Object.freeze(controller);
  }

  function refuse(reason) {
    log('warn', '[HybridWebMock] not installed: ' + reason);
    return inactiveController();
  }

  function install(options) {
    options = options || {};
    var win = typeof window !== 'undefined' ? window : global;

    // 1. Never inside a WKWebView (any page with message handlers), and never twice.
    if (active) {
      return refuse('the mock is already installed in this page.');
    }
    if (win.webkit && win.webkit.messageHandlers) {
      return refuse('this page runs inside a WKWebView, where the real bridge is used.');
    }

    // 2. An SDK loaded earlier has already decided it is not inside the app and cannot be changed.
    if (win.HybridWeb) {
      if (win.HybridWeb.isAvailable === false) {
        throw new Error('HybridWebMock.install() must run before the SDK loads: load and install the mock before the SDK.');
      }
      return refuse('the HybridWeb SDK is already available in this page.');
    }

    // 3. Only development hosts, unless the host is allowed by name.
    var location = win.location || global.location;
    if (!location) {
      return refuse('the page has no location to check the host against.');
    }
    var allowedHosts = Array.isArray(options.allowedHosts) ? options.allowedHosts : [];
    var hostname = String(location.hostname || '');
    var allowed = location.protocol === 'file:' || isDevelopmentHost(hostname) || allowedHosts.indexOf(hostname) !== -1;
    if (!allowed) {
      return refuse('host "' + hostname + '" is not a development host; pass allowedHosts to allow it.');
    }

    var version = options.version === undefined ? DEFAULT_VERSION : options.version;
    var nativeVersion = parseVersion(version);
    if (!nativeVersion) {
      throw new TypeError('HybridWebMock: version must look like "1.0"');
    }
    var events = Array.isArray(options.events) ? options.events.slice().sort() : [];
    var latency = numberOption('latency', options.latency, 0, 0);
    var requestTimeout = numberOption('requestTimeout', options.requestTimeout, DEFAULT_REQUEST_TIMEOUT, 0);
    var maxMessageBytes = numberOption('maxMessageBytes', options.maxMessageBytes, DEFAULT_MAX_MESSAGE_BYTES, 1);
    var origin = location.origin || (location.protocol + '//' + location.host);

    /** Registered methods: qualified name to `{ kind: 'handler' | 'fail' | 'deny', ... }`. */
    var registry = new Map();
    var calls = [];
    var handshaken = false;
    /** Requests that have not been answered yet. */
    var pending = new Set();

    function register(method, entry) {
      if (typeof method !== 'string' || method === '') {
        throw new TypeError('HybridWebMock: method must be a non-empty string');
      }
      registry.set(method, entry);
    }

    function copy(value) {
      return value === undefined ? null : JSON.parse(JSON.stringify(value));
    }

    function handshakeReply(message) {
      if (options.handshakeError) {
        return failureReply(message.id, String(options.handshakeError));
      }
      var negotiated = negotiate(nativeVersion, message.versions);
      if (negotiated === null) {
        return failureReply(message.id, 'version_mismatch');
      }
      handshaken = true;
      var methods = [];
      registry.forEach(function (entry, name) {
        if (entry.kind !== 'deny') {
          methods.push(name);
        }
      });
      return successReply(message.id, JSON.stringify({
        version: negotiated,
        methods: methods.sort(),
        events: events.slice()
      }));
    }

    /** Runs a registered handler and turns its outcome into reply text. */
    function runHandler(entry, message, params) {
      return new Promise(function (resolve) {
        // A synchronous throw and a rejected promise take the same path below.
        resolve(entry.handler(copy(params), {
          id: message.id,
          method: message.method,
          origin: origin,
          isMainFrame: true
        }));
      }).then(
        function (result) {
          if (result === undefined) {
            return successReply(message.id, 'null');
          }
          var text;
          try {
            text = JSON.stringify(result);
          } catch (encodingError) {
            text = undefined;
          }
          if (typeof text !== 'string') {
            return failureReply(message.id, 'internal_error', 'Result is not JSON-encodable');
          }
          return successReply(message.id, text);
        },
        function (thrown) {
          var known = thrown !== null && typeof thrown === 'object' ? mockErrors.get(thrown) : undefined;
          if (known) {
            return failureReply(message.id, known.code, known.message, known.details);
          }
          // Like the app, tell the page nothing; the developer sees the cause in the console.
          log('warn', '[HybridWebMock] handler for ' + message.method + ' threw:', thrown);
          return failureReply(message.id, 'internal_error');
        }
      );
    }

    /** The reply text for a request, once its outcome is known. */
    function outcomeFor(message, entry) {
      var params = message.params === undefined ? null : message.params;
      calls.push({ id: message.id, method: message.method, params: copy(params) });
      if (entry && entry.kind === 'deny') {
        return Promise.resolve(failureReply(message.id, 'not_authorized'));
      }
      if (!handshaken) {
        return Promise.resolve(failureReply(message.id, 'handshake_required'));
      }
      if (!entry) {
        return Promise.resolve(failureReply(message.id, 'method_not_found'));
      }
      if (entry.kind === 'fail') {
        return Promise.resolve(failureReply(message.id, entry.code, entry.message, entry.details));
      }
      return runHandler(entry, message, params);
    }

    /**
     * Answers a request once. Whatever settles it first wins (reply, timeout, navigation); anything
     * arriving later is dropped, and the timers are cleared.
     */
    function requestReply(message) {
      var entry = registry.get(message.method);
      return new Promise(function (resolve) {
        var request = { id: message.id, done: false, timer: null, delayTimer: null };
        function finish(text) {
          if (request.done) {
            return;
          }
          request.done = true;
          clearTimeout(request.timer);
          clearTimeout(request.delayTimer);
          pending.delete(request);
          if (utf8Length(text) > maxMessageBytes) {
            text = failureReply(message.id, 'payload_too_large', 'Result too large');
          }
          resolve(text);
        }
        request.cancel = function () {
          finish(failureReply(message.id, 'cancelled', 'Page navigated away'));
        };
        pending.add(request);
        request.timer = setTimeout(function () {
          finish(failureReply(message.id, 'timeout'));
        }, requestTimeout);
        var delay = entry && entry.kind === 'handler' && entry.options.latency !== undefined
          ? entry.options.latency : latency;
        outcomeFor(message, entry).then(function (text) {
          if (request.done) {
            return;
          }
          if (delay > 0) {
            request.delayTimer = setTimeout(function () { finish(text); }, delay);
          } else {
            finish(text);
          }
        });
      });
    }

    /** The id of an oversized message, when it can still be found, so the page gets its answer. */
    function idOfOversized(text) {
      try {
        var parsed = JSON.parse(text);
        return parsed && typeof parsed.id === 'string' ? parsed.id : '';
      } catch (parseError) {
        return '';
      }
    }

    function postMessage(text) {
      if (typeof text === 'string' && utf8Length(text) > maxMessageBytes) {
        return Promise.resolve(failureReply(idOfOversized(text), 'payload_too_large', 'Message too large'));
      }
      var message;
      try {
        message = typeof text === 'string' ? JSON.parse(text) : null;
      } catch (parseError) {
        message = null;
      }
      if (!message || typeof message !== 'object' || typeof message.id !== 'string') {
        return Promise.resolve(failureReply('', 'invalid_message', 'Body must be a JSON envelope'));
      }
      if (message.type === 'handshake') {
        return Promise.resolve(handshakeReply(message));
      }
      if (message.type === 'request' && typeof message.method === 'string') {
        return requestReply(message);
      }
      return Promise.resolve(failureReply(message.id, 'invalid_message', 'Unknown message type'));
    }

    var controller = {
      installed: true,
      handle: function (method, handler, handlerOptions) {
        if (typeof handler !== 'function') {
          throw new TypeError('HybridWebMock: handler must be a function');
        }
        var perMethod = {};
        if (handlerOptions && handlerOptions.latency !== undefined) {
          perMethod.latency = numberOption('latency', handlerOptions.latency, 0, 0);
        }
        register(method, { kind: 'handler', handler: handler, options: perMethod });
        return controller;
      },
      fail: function (method, code, message, details) {
        register(method, { kind: 'fail', code: String(code), message: message, details: details });
        return controller;
      },
      deny: function (method) {
        register(method, { kind: 'deny' });
        return controller;
      },
      emit: function (event, data) {
        var receive = win[RECEIVER_NAME];
        if (typeof receive !== 'function') {
          log('warn', '[HybridWebMock] emit("' + event + '") dropped: the SDK is not loaded.');
          return false;
        }
        if (events.indexOf(event) === -1) {
          log('warn', '[HybridWebMock] emit("' + event + '") dropped: the event is not declared in options.events.');
          return false;
        }
        if (!handshaken) {
          log('warn', '[HybridWebMock] emit("' + event + '") dropped: the page has not shaken hands yet.');
          return false;
        }
        var text;
        try {
          text = JSON.stringify({ type: 'event', name: event, data: data === undefined ? null : data });
        } catch (encodingError) {
          log('warn', '[HybridWebMock] emit("' + event + '") dropped: data is not JSON-encodable.');
          return false;
        }
        receive(text);
        return true;
      },
      simulateNavigation: function () {
        // Calls of the old document are answered cancelled; the new document has to shake hands again.
        Array.from(pending).forEach(function (request) { request.cancel(); });
        handshaken = false;
      },
      get calls() {
        return calls.map(function (call) { return { id: call.id, method: call.method, params: copy(call.params) }; });
      },
      clearCalls: function () { calls.length = 0; }
    };

    var methods = options.methods && typeof options.methods === 'object' ? options.methods : {};
    Object.keys(methods).forEach(function (name) { controller.handle(name, methods[name]); });

    // Only the transport: the SDK defines the event receiver itself when it finds the transport.
    var handlers = {};
    handlers[HANDLER_NAME] = { postMessage: postMessage };
    win.webkit = { messageHandlers: handlers };
    active = true;
    log('info', '[HybridWebMock] active on ' + (hostname || location.protocol) +
      ': native calls are simulated in this page, there is no app behind them.');
    return controller;
  }

  Object.defineProperty(global, 'HybridWebMock', {
    value: Object.freeze({ install: install, error: error }),
    enumerable: false,
    writable: true,
    configurable: true
  });
})(typeof window !== 'undefined' ? window : globalThis);
