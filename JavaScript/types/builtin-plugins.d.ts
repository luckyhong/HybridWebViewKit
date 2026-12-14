// Per-method typings of the built-in HybridWeb plugins. Shapes follow the plugins' `Codable` types in
// Sources/HybridWebCapabilities and Sources/HybridWebDeviceCapabilities.
//
// The interfaces are global so a host can add its own plugins by declaration merging (see the SDK docs), and so
// the same file works through npm, `/// <reference path>` and plain `// @ts-check` pages.
//
// Names are checked against Tests/HybridWebCapabilitiesTests/Fixtures/BuiltInPlugins.json by
// scripts/check-types.mjs. Format: one `'namespace.member': ...` entry per interface member, which may span
// several lines; see the header of that script.
//
// `params: void` means the method takes no parameters; a method whose parameters are all optional has an
// object type with optional members. A `result` of `null` means the call resolves with `null`.

/** One image as returned by `media.pickImages` and `camera.capture`: a JPEG data URL. */
export interface HybridWebImage {
  dataURL: string;
  width: number;
  height: number;
}

/** The network path as returned by `network.getStatus` and sent with `network.changed`. */
export interface HybridWebNetworkStatus {
  isConnected: boolean;
  type: 'wifi' | 'cellular' | 'wired' | 'other' | 'none';
  isExpensive: boolean;
  isConstrained: boolean;
}

/** Safe area insets in points. */
export interface HybridWebSafeArea {
  top: number;
  left: number;
  bottom: number;
  right: number;
}

/** A button added to the navigation bar by `navigation.setButtons`; needs a `title` or a `systemImage`. */
export type HybridWebNavigationButton =
  | {
      /** 1 to 32 ASCII letters, digits, `_` or `-`; unique among the buttons. */
      id: string;
      title: string;
      /** An SF Symbols name. */
      systemImage?: string;
    }
  | {
      /** 1 to 32 ASCII letters, digits, `_` or `-`; unique among the buttons. */
      id: string;
      title?: string;
      /** An SF Symbols name. */
      systemImage: string;
    };

declare global {
  /** Method name (`namespace.method`) to parameters and result. Hosts may add their own plugins by merging. */
  interface HybridWebMethodMap {
    'album.saveImage': {
      params: { dataURL: string };
      result: { saved: boolean };
    };
    'app.getInfo': {
      params: void;
      result: {
        appName: string;
        appVersion: string;
        appBuild: string;
        osName: string;
        osVersion: string;
        languages: string[];
        colorScheme: 'light' | 'dark';
        safeArea: HybridWebSafeArea;
        isVisible: boolean;
      };
    };
    'camera.capture': {
      params: { maxDimension?: number; quality?: number };
      /** `image` is `null` when the user cancelled. */
      result: { image: HybridWebImage | null };
    };
    'clipboard.readText': { params: void; result: { text: string | null } };
    'clipboard.writeText': { params: { text: string }; result: null };
    'file.download': { params: { url: string }; result: { started: boolean } };
    'haptics.impact': {
      params: { style?: 'light' | 'medium' | 'heavy' | 'soft' | 'rigid' };
      result: null;
    };
    'haptics.notification': { params: { type: 'success' | 'warning' | 'error' }; result: null };
    'haptics.selection': { params: void; result: null };
    'location.getCurrent': {
      params: void;
      result: {
        latitude: number;
        longitude: number;
        /** Horizontal accuracy in meters. */
        accuracy: number;
        /** Meters above sea level, `null` when unknown. */
        altitude: number | null;
        /** Milliseconds since 1970, like `Date.now()`. */
        timestamp: number;
        /** `false` when the user granted only approximate location. */
        isPrecise: boolean;
      };
    };
    'media.pickImages': {
      params: { maxCount?: number; maxDimension?: number; quality?: number };
      /** `images` is empty when the user cancelled. */
      result: { images: HybridWebImage[] };
    };
    'navigation.close': { params: void; result: null };
    'navigation.setBackInterception': { params: { enabled: boolean }; result: null };
    'navigation.setButtons': { params: { buttons: HybridWebNavigationButton[] }; result: null };
    /** `title: null` (or omitted) returns to the title the app configured. */
    'navigation.setTitle': { params: { title?: string | null }; result: null };
    'network.getStatus': { params: void; result: HybridWebNetworkStatus };
    'router.open': { params: { url: string }; result: { handled: boolean } };
    'router.openExternal': { params: { url: string }; result: { opened: boolean } };
    /** `text` is `null` when the user cancelled. */
    'scanner.scan': { params: void; result: { text: string | null } };
    'share.open': {
      /** At least `text` or `url` is required; `url` must be http(s). */
      params:
        | { title?: string; text: string; url?: string }
        | { title?: string; text?: string; url: string };
      result: { completed: boolean };
    };
    'storage.clear': { params: void; result: null };
    'storage.get': { params: { key: string }; result: { value: string | null } };
    'storage.keys': { params: void; result: { keys: string[] } };
    'storage.remove': { params: { key: string }; result: null };
    'storage.set': { params: { key: string; value: string }; result: null };
    'ui.actionSheet': {
      params: { title?: string; message?: string; options: string[]; cancelTitle?: string };
      /** `index` is `null` when the sheet was cancelled. */
      result: { index: number | null };
    };
    /** Resolves once the user dismissed the alert. */
    'ui.alert': { params: { title?: string; message: string; buttonTitle?: string }; result: null };
    'ui.confirm': {
      params: { title?: string; message: string; confirmTitle?: string; cancelTitle?: string };
      result: { confirmed: boolean };
    };
    'ui.hideLoading': { params: void; result: null };
    'ui.showLoading': { params: { message?: string }; result: null };
    /** `duration` is in seconds, 0.5 to 10 (default 2). */
    'ui.toast': { params: { message: string; duration?: number }; result: null };
  }

  /** Event name (`namespace.event`) to the data its listeners receive. Hosts may add their own by merging. */
  interface HybridWebEventMap {
    'app.lifecycle': { state: 'active' | 'inactive' | 'background' };
    'app.safeAreaChanged': HybridWebSafeArea;
    /** The color scheme the page is shown in. */
    'app.themeChanged': { colorScheme: 'light' | 'dark' };
    /** Whether the web view is in a window and the app is active. */
    'app.visibility': { visible: boolean };
    /** Sent instead of going back while back interception is enabled; carries no data. */
    'navigation.backRequested': null;
    'navigation.buttonTapped': { id: string };
    'network.changed': HybridWebNetworkStatus;
  }
}

/** `HybridWebMethodMap`, for `import type`. */
export type MethodMap = HybridWebMethodMap;
/** `HybridWebEventMap`, for `import type`. */
export type EventMap = HybridWebEventMap;
