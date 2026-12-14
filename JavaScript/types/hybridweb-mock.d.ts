// Types for the HybridWeb browser mock (`mock/hybridweb-mock.js`).
// The mock fakes the native side of the bridge so pages using the HybridWeb SDK can run in a desktop browser.
import type { HybridWebErrorCode } from './hybridweb';

export interface HybridWebMockOptions {
  /**
   * Hosts, besides the development hosts, where the mock may be installed. Matched exactly against the
   * host name. By default only localhost, 127.0.0.1, [::1], *.localhost, *.test and file: pages qualify.
   */
  allowedHosts?: string[];
  /** The protocol version negotiated in the handshake. Defaults to '1.0'. When the SDK does not speak its major version, calls fail with version_mismatch. */
  version?: string;
  /** Makes the handshake itself fail with this code, for example 'version_mismatch'. */
  handshakeError?: HybridWebErrorCode;
  /** Events the page may subscribe to, as `namespace.event`. */
  events?: string[];
  /** Delay in milliseconds before every call reply (the handshake is not delayed). Defaults to 0. Can also be set per method, see `handle()`. */
  latency?: number;
  /** Milliseconds from receiving a call until the reply is `timeout`, latency included. Defaults to 30000, like the app. */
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
  /** Registers or replaces a handler. */
  handle(method: string, handler: HybridWebMockHandler, options?: { latency?: number }): this;
  /** Makes a method always fail: it is listed in the handshake, and calls answer with this error (for example rejected_by_host or permission_denied). */
  fail(method: string, code: HybridWebErrorCode, message?: string, details?: unknown): this;
  /** Simulates access rules that do not grant the method: it is missing from the handshake and calls answer not_authorized. */
  deny(method: string): this;
  /** Sends an event through the receiver the SDK defines. Returns false (with a console warning) when the SDK is not loaded, the event is not declared, the page has not shaken hands yet, or the data is not JSON-encodable. */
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
  /** Creates the error a handler throws to answer with a failure of the given code. */
  error(code: HybridWebErrorCode, message?: string, details?: unknown): Error;
}

declare global {
  const HybridWebMock: HybridWebMockStatic;
}
