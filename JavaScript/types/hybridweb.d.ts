// Type declarations for the HybridWeb JavaScript SDK (src/hybridweb-bridge.js).
/// <reference path="./builtin-plugins.d.ts" />
export type {
  MethodMap as HybridWebMethodMap,
  EventMap as HybridWebEventMap,
  HybridWebImage,
  HybridWebNetworkStatus,
  HybridWebSafeArea,
  HybridWebNavigationButton
} from './builtin-plugins.js';

/** A stable error code. Codes are only ever added; plugins may add `namespace.code` codes. */
export type HybridWebErrorCode =
  | 'invalid_message'
  | 'invalid_params'
  | 'method_not_found'
  | 'not_authorized'
  | 'rejected_by_host'
  | 'permission_denied'
  | 'permission_restricted'
  | 'missing_usage_description'
  | 'unsupported'
  | 'timeout'
  | 'cancelled'
  | 'rate_limited'
  | 'payload_too_large'
  | 'handshake_required'
  | 'version_mismatch'
  | 'internal_error'
  | (string & {});

/**
 * A failed call. Branch on `code`; `message` is meant for developers.
 *
 * The package exports this as a type only: the SDK file has no module exports, so the class exists at
 * runtime only as `HybridWeb.HybridWebError`. Use `error instanceof HybridWeb.HybridWebError`.
 */
declare class HybridWebError extends Error {
  readonly name: 'HybridWebError';
  readonly code: HybridWebErrorCode;
  readonly details?: unknown;
  constructor(code: HybridWebErrorCode, message?: string, details?: unknown);
}
export type { HybridWebError };

/** What the app offers to this frame, as negotiated by the handshake. */
export interface HybridWebSessionInfo {
  /** Negotiated protocol version, for example `"1.0"`. */
  version: string;
  /** Methods this frame may call, `namespace.method`, sorted. */
  methods: string[];
  /** Events this frame may receive, `namespace.event`, sorted. */
  events: string[];
}

export interface HybridWebCallOptions {
  /** Milliseconds before the call fails with `timeout`. Defaults to the app's limit plus a margin. */
  timeout?: number;
}

/**
 * The arguments after the method name: none for a method without parameters, optional when every
 * parameter is optional, required otherwise.
 */
export type HybridWebCallArgs<
  M extends keyof HybridWebMethodMap,
  P = HybridWebMethodMap[M]['params']
> = [P] extends [void]
  ? [params?: undefined, options?: HybridWebCallOptions]
  : {} extends P
    ? [params?: P, options?: HybridWebCallOptions]
    : [params: P, options?: HybridWebCallOptions];

/**
 * `unknown` unless `Name` is a key of `Map`. For those it is a brand that no string satisfies, so
 * `Name & HybridWebUndeclared<…>` rejects declared names in the loose overloads. The brand's member name is
 * what the compiler shows when a declared method is called with arguments its declaration does not accept.
 */
export type HybridWebUndeclared<Name extends string, Map> = [Name] extends [keyof Map]
  ? { readonly 'declared name: pass the arguments its declaration requires': never }
  : unknown;

export interface HybridWebAPI {
  /** Version of this SDK. */
  readonly sdkVersion: string;
  /** Whether the page runs inside an app that provides the bridge. */
  readonly isAvailable: boolean;
  /** Completes the handshake once. Rejects with `unsupported` outside the app. */
  ready(): Promise<HybridWebSessionInfo>;
  /**
   * Calls `namespace.method` with JSON-serializable parameters; for methods without declared types. Names
   * declared in `HybridWebMethodMap` are rejected here (unless you pass an explicit `Result`), so wrong
   * parameters for a declared method are reported instead of falling through to this loose overload.
   */
  call<Result = unknown, M extends string = string>(method: M & HybridWebUndeclared<M, HybridWebMethodMap>, params?: unknown, options?: HybridWebCallOptions): Promise<Result>;
  /**
   * Calls a method declared in `HybridWebMethodMap`; parameters and result are typed. This overload comes
   * last so that the compiler reports a wrong argument against it.
   */
  call<M extends keyof HybridWebMethodMap>(method: M, ...args: HybridWebCallArgs<M>): Promise<HybridWebMethodMap[M]['result']>;
  /** Whether the app offers `method`; `false` until `ready()` resolved. */
  has(method: keyof HybridWebMethodMap | (string & {})): boolean;
  /** Subscribes to `namespace.event`; for events without declared types (declared names are rejected, as for `call`). */
  on<Data = unknown, E extends string = string>(event: E & HybridWebUndeclared<E, HybridWebEventMap>, listener: (data: Data) => void): () => void;
  /** Subscribes to an event declared in `HybridWebEventMap`; returns a function that unsubscribes. */
  on<E extends keyof HybridWebEventMap>(event: E, listener: (data: HybridWebEventMap[E]) => void): () => void;
  /** Removes a listener added with `on`. */
  off(event: string, listener: (data: never) => void): void;
  readonly HybridWebError: typeof HybridWebError;
}

declare global {
  interface Window {
    readonly HybridWeb: HybridWebAPI;
  }
  /** The SDK, as a global of the page (the same object as `window.HybridWeb`). */
  const HybridWeb: HybridWebAPI;
}
