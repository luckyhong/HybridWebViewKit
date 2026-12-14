// Tests the key extraction of scripts/check-types.mjs, which compares the built-in plugin typings with the manifest.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { extractKeys } from '../scripts/check-types.mjs';

const wrap = (methods, events = '') =>
  `declare global {\n  interface HybridWebMethodMap {\n${methods}\n  }\n  interface HybridWebEventMap {\n${events}\n  }\n}\n`;

test('single-line entries are extracted', () => {
  const result = extractKeys(
    wrap(
      "    'storage.get': { params: { key: string }; result: { value: string | null } };\n" +
        "    'storage.keys': { params: void; result: { keys: string[] } };",
      "    'app.visibility': { visible: boolean };"
    )
  );
  assert.deepEqual(result.errors, []);
  assert.deepEqual(result.methods, ['storage.get', 'storage.keys']);
  assert.deepEqual(result.events, ['app.visibility']);
});

test('testMultilineEntry: inner lines are not mistaken for entries', () => {
  const result = extractKeys(
    wrap(
      "    'ui.showAlert': {\n      params: {\n        title: string;\n        message?: string;\n      };\n      result: null;\n    };\n" +
        "    'ui.hide': { params: void; result: null };"
    )
  );
  assert.deepEqual(result.errors, []);
  assert.deepEqual(result.methods, ['ui.showAlert', 'ui.hide']);
});

test('comments and blank lines between entries are ignored', () => {
  const result = extractKeys(
    wrap("    /** Doc comment\n     * with { braces }\n     */\n\n    // line comment\n    'a.b': { params: void; result: null };")
  );
  assert.deepEqual(result.errors, []);
  assert.deepEqual(result.methods, ['a.b']);
});

test('an unrecognised line at depth 1 is reported with its line number', () => {
  const result = extractKeys(wrap("    'a.b': { params: void; result: null };\n    foo: string;"));
  assert.equal(result.errors.length, 1);
  assert.match(result.errors[0], /line 4\b/);
  assert.deepEqual(result.methods, ['a.b']);
});

test('a missing interface is an error', () => {
  const result = extractKeys(
    "declare global {\n  interface HybridWebMethodMap {\n    'a.b': { params: void; result: null };\n  }\n}\n"
  );
  assert.ok(result.errors.some((e) => e.includes('HybridWebEventMap')));
});

test('a second block of the same interface is reported with both line numbers', () => {
  const source =
    wrap("    'a.b': { params: void; result: null };") +
    "declare global {\n  interface HybridWebMethodMap {\n    'x.y': { params: void; result: null };\n  }\n}\n";
  const result = extractKeys(source);
  assert.equal(result.errors.length, 1);
  assert.match(result.errors[0], /HybridWebMethodMap is declared more than once \(lines 2, 10\)/);
});

test('an interface name mentioned in a comment is not a second declaration', () => {
  const result = extractKeys("// Extend interface HybridWebMethodMap in your own file.\n" + wrap("    'a.b': { params: void; result: null };"));
  assert.deepEqual(result.errors, []);
  assert.deepEqual(result.methods, ['a.b']);
});

test('a second entry on the same line is reported with its line number', () => {
  const result = extractKeys(
    wrap("    'a.b': { params: void; result: null }; 'x.y': { params: void; result: null };\n    'c.d': { params: { 'e.f': string }; result: null };")
  );
  assert.equal(result.errors.length, 1);
  assert.match(result.errors[0], /line 3 has more than one entry/);
  assert.deepEqual(result.methods, ['a.b', 'c.d']);
});
