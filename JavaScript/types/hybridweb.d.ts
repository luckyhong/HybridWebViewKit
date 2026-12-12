// Type declarations for the HybridWeb JavaScript SDK (src/hybridweb-bridge.js).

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

/** A failed call. Branch on `code`; `message` is meant for developers. */
export declare class HybridWebError extends Error {
  readonly name: 'HybridWebError';
  readonly code: HybridWebErrorCode;
  readonly details?: unknown;
  constructor(code: HybridWebErrorCode, message?: string, details?: unknown);
}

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

export interface HybridWebAPI {
  /** Version of this SDK. */
  readonly sdkVersion: string;
  /** Whether the page runs inside an app that provides the bridge. */
  readonly isAvailable: boolean;
  /** Completes the handshake once. Rejects with `unsupported` outside the app. */
  ready(): Promise<HybridWebSessionInfo>;
  /** Calls `namespace.method` with JSON-serializable parameters. */
  call<Result = unknown>(method: string, params?: unknown, options?: HybridWebCallOptions): Promise<Result>;
  /** Whether the app offers `method`; `false` until `ready()` resolved. */
  has(method: string): boolean;
  /** Subscribes to `namespace.event`; returns a function that unsubscribes. */
  on<Data = unknown>(event: string, listener: (data: Data) => void): () => void;
  /** Removes a listener added with `on`. */
  off(event: string, listener: (data: never) => void): void;
  readonly HybridWebError: typeof HybridWebError;
}

declare global {
  interface Window {
    readonly HybridWeb: HybridWebAPI;
  }
}
