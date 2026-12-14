// Tests the checks of scripts/check-npm-package.mjs, which guard what `npm publish` would ship.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  checkFilesExist,
  checkVersion,
  checkLicense,
  checkPackList,
  EXPECTED_FILES
} from '../scripts/check-npm-package.mjs';

test('a version that differs from SDK_VERSION is reported with both values', () => {
  const problems = checkVersion('1.1.0', "var SDK_VERSION = '1.0.0';");
  assert.equal(problems.length, 1);
  assert.match(problems[0], /1\.1\.0/);
  assert.match(problems[0], /1\.0\.0/);
  assert.deepEqual(checkVersion('1.1.0', "var SDK_VERSION = '1.1.0';"), []);
});

test('a missing SDK_VERSION is an error', () => {
  assert.equal(checkVersion('1.1.0', 'nothing here').length, 1);
});

test('a LICENSE that differs from the root one is reported', () => {
  assert.deepEqual(checkLicense(Buffer.from('MIT'), Buffer.from('MIT')), []);
  assert.equal(checkLicense(Buffer.from('MIT\n'), Buffer.from('MIT')).length, 1);
});

test('the expected pack list passes', () => {
  assert.deepEqual(checkPackList([...EXPECTED_FILES].reverse()), []);
});

test('unexpected files are listed by name', () => {
  const problems = checkPackList([...EXPECTED_FILES, 'test/sdk.test.mjs']);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /test\/sdk\.test\.mjs/);
});

test('missing files are listed by name', () => {
  const problems = checkPackList(EXPECTED_FILES.filter((f) => f !== 'types/hybridweb-mock.d.ts'));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /types\/hybridweb-mock\.d\.ts/);
});

test('secret-looking files are called out', () => {
  for (const name of ['.env', '.env.local', '.npmrc', 'config.npmrc', 'api-token.txt', 'src/Token.json']) {
    const problems = checkPackList([...EXPECTED_FILES, name]);
    assert.ok(problems.some((p) => p.includes(name) && /secret|env/i.test(p)), name);
  }
});

test('missing referenced files are reported', () => {
  const pkg = {
    name: 'x',
    main: 'a.js',
    types: 'a.d.ts',
    files: ['a.js', 'dir/'],
    exports: { '.': { types: './a.d.ts', default: './a.js' }, './package.json': './package.json' }
  };
  const present = new Set(['a.js', 'package.json']);
  const problems = checkFilesExist(pkg, (path) => present.has(path));
  assert.ok(problems.some((p) => p.includes('a.d.ts')));
  assert.ok(problems.some((p) => p.includes('dir/')));
  assert.ok(!problems.some((p) => p.includes('package.json')));
});
