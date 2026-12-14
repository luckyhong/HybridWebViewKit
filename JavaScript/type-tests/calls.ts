// Type tests for HybridWeb.call / on / has. Compiled with `tsc`; `@ts-expect-error` lines must fail to compile.
import type { HybridWebMethodMap, HybridWebEventMap } from '../types/hybridweb.js';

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

  // Methods without declared types keep the loose overload.
  const custom: { n: number } = await HybridWeb.call<{ n: number }>('custom.method');
  const unknownResult: unknown = await HybridWeb.call('custom.other', { any: 'thing' });
  // An explicit result type opts out of per-method typing, also for declared names (code written against the
  // 1.0 types keeps compiling).
  const legacy: { value: string } = await HybridWeb.call<{ value: string }>('storage.get', { key: 1 });
  void [custom, unknownResult, legacy];

  // A merged host plugin is typed as well.
  const hello: { text: string } = await HybridWeb.call('greeting.hello', { name: 'Ada' });
  // @ts-expect-error name must be a string
  await HybridWeb.call('greeting.hello', { name: 1 });
  void hello;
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
  HybridWeb.on('greeting.changed', (data) => {
    const count: number = data.count;
    void count;
  });
  HybridWeb.on('navigation.backRequested', (data) => {
    const none: null = data;
    void none;
  });
  // @ts-expect-error the data is typed: `visible` is a boolean
  HybridWeb.on('app.visibility', (data) => { const wrong: string = data.visible; void wrong; });
  // Undeclared events keep the loose overload.
  HybridWeb.on<{ x: number }>('custom.event', (data) => void data.x);
}

function has(): void {
  const a: boolean = HybridWeb.has('storage.get');
  const b: boolean = HybridWeb.has('custom.method');
  void [a, b];
}

// The exported aliases are the global interfaces.
const names: Array<keyof HybridWebMethodMap> = ['storage.get'];
const eventNames: Array<keyof HybridWebEventMap> = ['app.visibility'];
void [calls, events, has, names, eventNames];
