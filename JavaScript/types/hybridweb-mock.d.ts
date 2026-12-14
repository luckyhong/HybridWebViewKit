// Types for the HybridWeb browser mock (`mock/hybridweb-mock.js`).
// The mock fakes the native side of the bridge so pages using the HybridWeb SDK can run in a desktop browser.
import type { HybridWebErrorCode, HybridWebUndeclared } from './hybridweb.js';

export interface HybridWebMockOptions {
  /**
   * Hosts, besides the development hosts, where the mock may be installed. Matched exactly against the
   * host name, ignoring case. By default only localhost, 127.0.0.1, [::1], *.localhost, *.test and file: pages qualify.
   */
  allowedHosts?: string[];
  /** The protocol version negotiated in the handshake. Defaults to '1.0'. When the SDK does not speak its major version, calls fail with version_mismatch. */
  version?: string;
  /** Makes the handshake itself fail with this code, for example 'version_mismatch'. */
  handshakeError?: HybridWebErrorCode;
  /** Events the page may subscribe to, as `namespace.event`; anything else throws a `TypeError`. */
  events?: string[];
  /** Delay in milliseconds before every call reply (the handshake is not delayed). Defaults to 0. Can also be set per method, see `handle()`. */
  latency?: number;
  /** Milliseconds (at least 1) from receiving a call until the reply is `timeout`, latency included. Defaults to 30000, like the app. */
  requestTimeout?: number;
  /** Byte limit of one message. Defaults to 1048576. Larger calls, and larger results, are answered with `payload_too_large`. */
  maxMessageBytes?: number;
  /** Handlers registered at install time. */
  methods?: Record<string, HybridWebMockHandler>;
}

export interface HybridWebMockContext {
  id: string;
  method: string;
  origin: string;
  isMainFrame: boolean;
}

/**
 * Answers one call. Return the result (it is JSON-encoded and decoded, so the SDK sees a copy), or throw
 * `HybridWebMock.error(...)` to fail with a specific code. Any other error becomes `internal_error`.
 */
export type HybridWebMockHandler = (params: unknown, context: HybridWebMockContext) => unknown | Promise<unknown>;

export interface HybridWebMockController {
  /** `false` when installation was refused (for example inside a WKWebView or on a non-development host). */
  readonly installed: boolean;
  /**
   * Registers or replaces a handler. `method` must look like `namespace.name`, otherwise a `TypeError` is thrown.
   * The SDK shakes hands as it loads: a method registered afterwards can be called but is not listed by
   * `HybridWeb.ready()` or `has()` until the page shakes hands again (after `simulateNavigation()`, at the page's
   * next call). Register everything before the SDK loads.
   *
   * This overload takes methods without declared types (for example a host plugin you did not add to
   * `HybridWebMethodMap`).
   */
  handle<Result = unknown, M extends string = string>(
    method: M & HybridWebUndeclared<M, HybridWebMethodMap>,
    handler: (params: unknown, context: HybridWebMockContext) => Result | Promise<Result>,
    options?: { latency?: number }
  ): this;
  /**
   * The same for a method declared in `HybridWebMethodMap`: the handler's parameters and result are typed.
   * Declared names are rejected by the loose overload above unless you pass an explicit `Result`
   * (`handle<Result>('app.getInfo', …)`), so a wrong result shape is an error rather than silently accepted.
   * This overload comes last so that the compiler reports a wrong handler against it.
   */
  handle<M extends keyof HybridWebMethodMap>(
    method: M,
    handler: (
      params: HybridWebMethodMap[M]['params'],
      context: HybridWebMockContext
    ) => HybridWebMethodMap[M]['result'] | Promise<HybridWebMethodMap[M]['result']>,
    options?: { latency?: number }
  ): this;
  /**
   * Makes a method always fail: it is listed in the handshake, and calls answer with this error (for example
   * rejected_by_host or permission_denied). Throws a `TypeError` when `details` is not JSON-encodable. `message`
   * is converted with `String()`. Like `handle()`, it is only listed after the next handshake when registered
   * after the SDK loaded.
   */
  fail(method: string, code: HybridWebErrorCode, message?: string, details?: unknown): this;
  /**
   * Simulates access rules that do not grant the method: it is missing from the handshake and calls answer
   * not_authorized. When registered after the SDK loaded, `HybridWeb.has()` still reports the method until the
   * page shakes hands again (after `simulateNavigation()`, at the page's next call).
   */
  deny(method: string): this;
  /**
   * Sends an event through the receiver the SDK defines. Returns false (with a console warning) when the SDK is
   * not loaded, the event is not declared, the page has not shaken hands yet, the data is not JSON-encodable, or
   * the message exceeds `maxMessageBytes`. Events arrive asynchronously, as in the app: `emit` returns at once and
   * the listeners run in a later task; an event is dropped if `simulateNavigation()` runs before delivery.
   */
  emit(event: string, data?: unknown): boolean;
  /** Simulates the page loading a new document: pending calls answer cancelled, the handshake is void and the SDK shakes hands again on its next call. */
  simulateNavigation(): void;
  /** Copies of the calls received so far, in order (the handshake is not included). */
  readonly calls: ReadonlyArray<{ id: string; method: string; params: unknown }>;
  clearCalls(): void;
}

export interface HybridWebMockStatic {
  /** Installs the fake transport. Must run before the SDK loads. */
  install(options?: HybridWebMockOptions): HybridWebMockController;
  /**
   * Creates the error a handler throws to answer with a failure of the given code. Throws a `TypeError` when
   * `details` is not JSON-encodable (BigInt, cycles, a function); `message` is converted with `String()`.
   */
  error(code: HybridWebErrorCode, message?: string, details?: unknown): Error;
}

declare global {
  interface Window {
    readonly HybridWebMock: HybridWebMockStatic;
  }
  /** The mock, as a global of the page (the same object as `window.HybridWebMock`). */
  const HybridWebMock: HybridWebMockStatic;
}
