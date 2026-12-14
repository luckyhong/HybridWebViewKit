#!/usr/bin/env node
// Checks that the per-method typings of the built-in plugins (types/builtin-plugins.d.ts) name exactly the
// methods and events listed in the shared manifest Tests/HybridWebCapabilitiesTests/Fixtures/BuiltInPlugins.json,
// which a Swift test checks against the real plugins. Node standard library only.
//
// Format rules for types/builtin-plugins.d.ts (the script fails instead of guessing when they are broken):
//  - Only the bodies of `interface HybridWebMethodMap {` and `interface HybridWebEventMap {` are read; both
//    must exist, and each name may occur only once in the file (a second, merged block would not be read).
//  - Braces are counted to find the nesting depth. Every non-blank line directly inside an interface
//    (depth 1) that is not a comment (`//`, `/*`, `*`) must start with a quoted key, `'namespace.member':`.
//    A key may be followed by a type spread over several lines; lines deeper than depth 1 are skipped.
//  - One entry per line: a depth-1 line may not contain a second `'namespace.member':` key.
//  - Comments must be on their own lines; a block comment that starts after code on the same line is not
//    recognised.
//  - The set of keys must equal the manifest's `namespace.method` (methods) and `namespace.event` (events)
//    names; extra and missing keys are listed separately.
// Exit code 0 when everything matches, 1 otherwise.

import { readFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';

const KEY_PATTERN = /^'([A-Za-z][A-Za-z0-9]*\.[A-Za-z][A-Za-z0-9]*)'\s*:/;
const NAME_PATTERN = /^[A-Za-z][A-Za-z0-9]*\.[A-Za-z][A-Za-z0-9]*$/;

/** Removes string literals and a trailing line comment so braces inside them are not counted. */
function stripForBraces(line) {
  return line.replace(/'[^']*'|"[^"]*"|`[^`]*`/g, '').replace(/\/\/.*$/, '');
}

/** Counts the quoted `'namespace.member':` keys that stand directly at depth 1 of a line starting at depth 1. */
function countTopLevelKeys(line) {
  let depth = 1;
  let count = 0;
  for (let index = 0; index < line.length; index += 1) {
    const char = line[index];
    if (char === '/' && line[index + 1] === '/') break;
    if (char === "'" || char === '"' || char === '`') {
      const end = line.indexOf(char, index + 1);
      if (end === -1) break;
      const text = line.slice(index + 1, end);
      if (depth === 1 && NAME_PATTERN.test(text) && /^\s*:/.test(line.slice(end + 1))) count += 1;
      index = end;
    } else if (char === '{') {
      depth += 1;
    } else if (char === '}') {
      depth -= 1;
    }
  }
  return count;
}

function extractInterface(lines, name) {
  const declaration = new RegExp(`\\binterface\\s+${name}\\b`);
  const isCommentText = (line) => /^\s*(\/\/|\/\*|\*)/.test(line);
  const occurrences = lines.flatMap((line, index) =>
    declaration.test(line) && !isCommentText(line) ? [index + 1] : []
  );
  if (occurrences.length > 1) {
    return {
      keys: [],
      errors: [`interface ${name} is declared more than once (lines ${occurrences.join(', ')}); keep a single block`]
    };
  }
  const start = lines.findIndex((line) => new RegExp(`\\binterface\\s+${name}\\s*\\{`).test(line));
  if (start === -1) {
    return { keys: [], errors: [`interface ${name} not found`] };
  }
  const keys = [];
  const errors = [];
  let depth = 0;
  let inBlockComment = false;
  for (let index = start; index < lines.length; index += 1) {
    const line = lines[index].trim();
    const isFirst = index === start;
    if (!isFirst && depth === 1 && line !== '') {
      const isComment = inBlockComment || line.startsWith('//') || line.startsWith('/*') || line.startsWith('*');
      if (!isComment && !line.startsWith('}')) {
        const match = KEY_PATTERN.exec(line);
        if (match) {
          keys.push(match[1]);
          if (countTopLevelKeys(line) > 1) {
            errors.push(`${name}: line ${index + 1} has more than one entry; put each 'namespace.member': on its own line`);
          }
        } else {
          errors.push(`${name}: line ${index + 1} is not an entry like 'namespace.member': ${line}`);
        }
      }
    }
    const isCommentLine = inBlockComment || line.startsWith('*') || line.startsWith('/*') || line.startsWith('//');
    if (line.startsWith('/*') && !line.includes('*/')) {
      inBlockComment = true;
    } else if (inBlockComment && line.includes('*/')) {
      inBlockComment = false;
    }
    if (!isCommentLine) {
      const code = stripForBraces(line);
      for (const char of code) {
        if (char === '{') depth += 1;
        if (char === '}') depth -= 1;
      }
      if (depth <= 0) {
        return { keys, errors };
      }
    }
  }
  errors.push(`interface ${name} is not closed`);
  return { keys, errors };
}

/**
 * Reads the keys of `HybridWebMethodMap` and `HybridWebEventMap` from declaration source text.
 * @returns {{ methods: string[], events: string[], errors: string[] }} Keys in source order, and problems found.
 */
export function extractKeys(source) {
  const lines = source.split('\n');
  const methods = extractInterface(lines, 'HybridWebMethodMap');
  const events = extractInterface(lines, 'HybridWebEventMap');
  return { methods: methods.keys, events: events.keys, errors: [...methods.errors, ...events.errors] };
}

/** Compares two key lists; returns messages for extra and missing keys. */
function compare(label, actual, expected) {
  const problems = [];
  const actualSet = new Set(actual);
  const expectedSet = new Set(expected);
  const extra = actual.filter((key) => !expectedSet.has(key));
  const missing = expected.filter((key) => !actualSet.has(key));
  if (extra.length > 0) problems.push(`${label} typed but not in the manifest: ${extra.join(', ')}`);
  if (missing.length > 0) problems.push(`${label} in the manifest but not typed: ${missing.join(', ')}`);
  const duplicates = actual.filter((key, index) => actual.indexOf(key) !== index);
  if (duplicates.length > 0) problems.push(`${label} typed twice: ${duplicates.join(', ')}`);
  return problems;
}

function main() {
  const typesURL = new URL('../types/builtin-plugins.d.ts', import.meta.url);
  const manifestURL = new URL('../../Tests/HybridWebCapabilitiesTests/Fixtures/BuiltInPlugins.json', import.meta.url);
  const { methods, events, errors } = extractKeys(readFileSync(typesURL, 'utf8'));
  const manifest = JSON.parse(readFileSync(manifestURL, 'utf8'));
  const expectedMethods = manifest.flatMap((entry) => entry.methods.map((name) => `${entry.namespace}.${name}`));
  const expectedEvents = manifest.flatMap((entry) => entry.events.map((name) => `${entry.namespace}.${name}`));
  const problems = [
    ...errors,
    ...compare('methods', methods, expectedMethods),
    ...compare('events', events, expectedEvents)
  ];
  if (problems.length > 0) {
    console.error(`check-types: ${fileURLToPath(typesURL)} does not match the manifest`);
    problems.forEach((problem) => console.error(`  ${problem}`));
    console.error('Update types/builtin-plugins.d.ts and Fixtures/BuiltInPlugins.json together.');
    process.exit(1);
  }
  console.log(`check-types: ${methods.length} methods and ${events.length} events match the manifest`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}
