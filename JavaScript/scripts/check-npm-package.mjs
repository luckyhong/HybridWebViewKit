#!/usr/bin/env node
// Checks that `npm publish` would ship exactly what it should (node standard library only):
//  1. every file that `main`, `types`, `files`, `exports` and `typesVersions` point to exists;
//  2. `version` equals SDK_VERSION in src/hybridweb-bridge.js;
//  3. JavaScript/LICENSE is a byte-for-byte copy of the LICENSE in the repository root;
//  4. `npm pack --dry-run --json` lists exactly EXPECTED_FILES, and nothing that looks like a secret or an
//     environment file (`.env*`, `*.npmrc`, `*token*`).
// `npm pack --dry-run` needs no login and uploads nothing. Exit code 0 when everything matches, 1 otherwise.

import { existsSync, readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const EXPECTED_FILES = [
  'LICENSE',
  'README.md',
  'mock/hybridweb-mock.js',
  'package.json',
  'src/hybridweb-bridge.js',
  'types/builtin-plugins.d.ts',
  'types/hybridweb-mock.d.ts',
  'types/hybridweb.d.ts'
];

const SECRET_PATTERN = /(^|\/)(\.env[^/]*|[^/]*\.npmrc|\.npmrc|[^/]*token[^/]*)$/i;

function exportTargets(value) {
  if (typeof value === 'string') return [value];
  if (value && typeof value === 'object') return Object.values(value).flatMap(exportTargets);
  return [];
}

/** Reports files named by `main`, `types`, `files`, `exports` and `typesVersions` that `exists(path)` denies. */
export function checkFilesExist(pkg, exists) {
  const references = [
    ['main', pkg.main],
    ['types', pkg.types],
    ...(pkg.files ?? []).map((path) => ['files', path]),
    ...exportTargets(pkg.exports).map((path) => ['exports', path]),
    ...exportTargets(pkg.typesVersions).map((path) => ['typesVersions', path])
  ].filter(([, path]) => typeof path === 'string');
  const problems = [];
  for (const [field, path] of references) {
    const normalized = path.replace(/^\.\//, '');
    if (!exists(normalized)) problems.push(`${field} points to ${path}, which does not exist`);
  }
  return problems;
}

/** `version` must equal the SDK_VERSION constant in the SDK source. */
export function checkVersion(version, sdkSource) {
  const match = /SDK_VERSION\s*=\s*'([^']+)'/.exec(sdkSource);
  if (!match) return ['SDK_VERSION not found in src/hybridweb-bridge.js'];
  if (match[1] !== version) {
    return [`package.json version ${version} differs from SDK_VERSION ${match[1]} in src/hybridweb-bridge.js`];
  }
  return [];
}

/** The package LICENSE must be a byte-for-byte copy of the root one. */
export function checkLicense(packageLicense, rootLicense) {
  return Buffer.compare(packageLicense, rootLicense) === 0
    ? []
    : ['JavaScript/LICENSE differs from the LICENSE in the repository root; copy it again'];
}

/** The pack list must equal EXPECTED_FILES; secret-looking files get their own message. */
export function checkPackList(files) {
  const problems = [];
  const actual = new Set(files);
  const expected = new Set(EXPECTED_FILES);
  const secrets = files.filter((file) => SECRET_PATTERN.test(file));
  if (secrets.length > 0) problems.push(`pack list contains secret or environment files: ${secrets.join(', ')}`);
  const extra = files.filter((file) => !expected.has(file) && !secrets.includes(file));
  const missing = EXPECTED_FILES.filter((file) => !actual.has(file));
  if (extra.length > 0) problems.push(`pack list has unexpected files: ${extra.join(', ')}`);
  if (missing.length > 0) problems.push(`pack list is missing files: ${missing.join(', ')}`);
  return problems;
}

/**
 * Runs `npm pack --dry-run --json` in `packageDir` and returns the packed paths, or the problem when it
 * fails (with npm's own error output, so a failure during `prepublishOnly` explains itself).
 * `run` is `execFileSync`; tests pass a stand-in.
 */
export function packFileList(packageDir, run = execFileSync) {
  try {
    const output = run('npm', ['pack', '--dry-run', '--json', '--ignore-scripts'], {
      cwd: packageDir,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe']
    });
    return { files: JSON.parse(output)[0].files.map((entry) => entry.path), problems: [] };
  } catch (error) {
    // execFileSync puts stderr into the message as well; keep the first line and append stderr once.
    const summary = String(error.message).split('\n')[0];
    const stderr = String(error.stderr ?? '').trim();
    const detail = stderr ? `\n${stderr}` : '';
    return { files: [], problems: [`npm pack --dry-run failed: ${summary}${detail}`] };
  }
}

function main() {
  const packageDir = fileURLToPath(new URL('..', import.meta.url));
  const rootDir = fileURLToPath(new URL('../..', import.meta.url));
  const pkg = JSON.parse(readFileSync(`${packageDir}package.json`, 'utf8'));
  const problems = [
    ...checkFilesExist(pkg, (path) => existsSync(`${packageDir}${path}`)),
    ...checkVersion(pkg.version, readFileSync(`${packageDir}src/hybridweb-bridge.js`, 'utf8')),
    ...checkLicense(readFileSync(`${packageDir}LICENSE`), readFileSync(`${rootDir}LICENSE`))
  ];
  if (pkg.name !== 'hybridweb-bridge') problems.push(`package name is ${pkg.name}, expected hybridweb-bridge`);
  const pack = packFileList(packageDir);
  const files = pack.files;
  problems.push(...pack.problems);
  if (pack.problems.length === 0) problems.push(...checkPackList(files));
  if (problems.length > 0) {
    console.error('check-npm-package: the package is not ready to publish');
    problems.forEach((problem) => console.error(`  ${problem}`));
    process.exit(1);
  }
  console.log(`check-npm-package: ${pkg.name}@${pkg.version} packs ${files.length} files as expected`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}
