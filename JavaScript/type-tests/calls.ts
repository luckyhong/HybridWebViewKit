// Type tests for HybridWeb.call / on / has. Compiled with `tsc`; `@ts-expect-error` lines must fail to compile.
import type { HybridWebMethodMap, HybridWebEventMap, HybridWebError } from '../types/hybridweb.js';
// A value import of the error class compiles only as a type: using it as a value is an error (see `errors`).
import { HybridWebError as HybridWebErrorValue } from '../types/hybridweb.js';

// The host plugin 'greeting.*' is declared by Example/BrowserPreview/greeting.d.ts (included by the tsconfig files),
// the same declaration merging that the documentation shows.

async function calls(): Promise<void> {
  const stored: { value: string | null } = await HybridWeb.call('storage.get', { key: 'a' });
  const viaWindow: { keys: string[] } = await window.HybridWeb.call('storage.keys');
  const nothing: null = await HybridWeb.call('storage.set', { key: 'a', value: 'b' });
  await HybridWeb.call('storage.get', { key: 'a' }, { timeout: 1000 });
  await HybridWeb.call('haptics.selection');
  await HybridWeb.call('haptics.impact');
  await HybridWeb.call('haptics.impact', { style: 'heavy' });
  await HybridWeb.call('navigation.setTitle', { title: null });
  await HybridWeb.call('share.open', { url: 'https://example.com' });
  const confirmed: boolean = (await HybridWeb.call('ui.confirm', { message: 'Sure?' })).confirmed;
  const index: number | null = (await HybridWeb.call('ui.actionSheet', { options: ['a'] })).index;
  void [stored, viaWindow, nothing, confirmed, index];

  // @ts-expect-error key must be a string
  await HybridWeb.call('storage.get', { key: 1 });
  // @ts-expect-error required parameters are missing
  await HybridWeb.call('storage.get');
  // @ts-expect-error unknown impact style
  await HybridWeb.call('haptics.impact', { style: 'huge' });
  // @ts-expect-error share needs text or url
  await HybridWeb.call('share.open', { title: 'x' });
  // @ts-expect-error the result has no such member
  (await HybridWeb.call('storage.get', { key: 'a' })).nope;
  // @ts-expect-error a call option is misspelled
  await HybridWeb.call('storage.get', { key: 'a' }, { timeot: 1 });
  // @ts-expect-error a method without parameters takes none
  await HybridWeb.call('storage.keys', { key: 'a' });

  // A navigation button needs a title or a systemImage.
  await HybridWeb.call('navigation.setButtons', {
    buttons: [{ id: 'a', title: 'A' }, { id: 'b', systemImage: 'star' }, { id: 'c', title: 'C', systemImage: 'star' }]
  });
  // @ts-expect-error a button with neither title nor systemImage
  await HybridWeb.call('navigation.setButtons', { buttons: [{ id: 'a' }] });

  // Methods without declared types keep the loose overload.
  const custom: { n: number } = await HybridWeb.call<{ n: number }>('custom.method');
  const unknownResult: unknown = await HybridWeb.call('custom.other', { any: 'thing' });
  // An explicit result type opts out of per-method typing, also for declared names (code written against the
  // 1.0 types keeps compiling).
  const legacy: { value: string } = await HybridWeb.call<{ value: string }>('storage.get', { key: 1 });
  void [custom, unknownResult, legacy];

  // A merged host plugin is typed as well.
  const hello: { text: string; count: number } = await HybridWeb.call('greeting.hello', { name: 'Ada' });
  const ticks: number = (await HybridWeb.call('greeting.countdown', { from: 3 })).ticks;
  await HybridWeb.call('greeting.wait', { seconds: 3 }, { timeout: 1000 });
  await HybridWeb.call('greeting.fail');
  // @ts-expect-error name must be a string
  await HybridWeb.call('greeting.hello', { name: 1 });
  // @ts-expect-error countdown needs `from`
  await HybridWeb.call('greeting.countdown');
  void [hello, ticks];
}

function events(): void {
  const off: () => void = HybridWeb.on('app.visibility', (data) => {
    const visible: boolean = data.visible;
    void visible;
  });
  off();
  HybridWeb.on('app.themeChanged', (data) => {
    const scheme: 'light' | 'dark' = data.colorScheme;
    void scheme;
  });
  HybridWeb.on('greeting.tick', (data) => {
    const remaining: number = data.remaining;
    void remaining;
  });
  HybridWeb.on('navigation.backRequested', (data) => {
    const none: null = data;
    void none;
  });
  // @ts-expect-error the data is typed: `visible` is a boolean
  HybridWeb.on('app.visibility', (data) => { const wrong: string = data.visible; void wrong; });
  // @ts-expect-error the listener expects data of another shape
  HybridWeb.on('app.visibility', (data: { visible: string }) => void data);
  // Undeclared events keep the loose overload.
  HybridWeb.on<{ x: number }>('custom.event', (data) => void data.x);
}

async function errors(): Promise<void> {
  try {
    await HybridWeb.call('storage.get', { key: 'a' });
  } catch (error) {
    // The runtime class is HybridWeb.HybridWebError; the package exports the type only.
    if (error instanceof HybridWeb.HybridWebError) {
      const typed: HybridWebError = error;
      const code: HybridWebError['code'] = typed.code;
      void code;
    }
    // @ts-expect-error HybridWebError is exported as a type, not as a value (the SDK file has no exports)
    if (error instanceof HybridWebErrorValue) void error;
  }
}

function has(): void {
  const a: boolean = HybridWeb.has('storage.get');
  const b: boolean = HybridWeb.has('custom.method');
  void [a, b];
}

// The exported aliases are the global interfaces.
const names: Array<keyof HybridWebMethodMap> = ['storage.get'];
const eventNames: Array<keyof HybridWebEventMap> = ['app.visibility'];
void [calls, events, errors, has, names, eventNames];
