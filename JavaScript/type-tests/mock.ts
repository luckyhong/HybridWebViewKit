// Type tests for HybridWebMock. Compiled with `tsc`; `@ts-expect-error` lines must fail to compile.
import '../types/hybridweb-mock.js';

const controller = HybridWebMock.install({ latency: 5 });
const sameThroughWindow: typeof controller = window.HybridWebMock.install();
void sameThroughWindow;

// Typed handlers: parameters and result are inferred from the method map.
controller.handle('storage.get', (params) => ({ value: params.key }));
controller.handle('storage.keys', () => ({ keys: ['a'] }));
controller.handle('storage.get', async (params, context) => ({ value: params.key + context.origin }), { latency: 10 });
controller.handle('haptics.selection', () => null);

// @ts-expect-error the result of storage.get has a `value`
controller.handle('storage.get', () => ({ nope: 1 }));
// @ts-expect-error the parameters have no such member
controller.handle('storage.get', (params) => ({ value: params.nope }));
// @ts-expect-error storage.set resolves with null
controller.handle('storage.set', () => ({ ok: true }));

// Methods without declared types keep the loose string overload.
controller.handle('custom.method', (params) => ({ echoed: params }));

// Errors are created with the static helper.
controller.handle('storage.get', () => {
  throw HybridWebMock.error('permission_denied', 'No');
});
const failure: Error = window.HybridWebMock.error('timeout');
void failure;
