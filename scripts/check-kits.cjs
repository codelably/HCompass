#!/usr/bin/env node
// Read-only release checks. Run from a clean checkout, or pass --archives <build-project>.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const assert = require('node:assert/strict');

const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(file, 'utf8').replaceAll('\r\n', '\n');
const json = file => JSON.parse(read(file));
const manifest = dir => json(path.join(dir, 'oh-package.json5'));

function inspectSource(dir, kits, overrides) {
  const pkg = manifest(dir);
  const id = path.basename(dir);
  assert.equal(pkg.name, '@codelably/' + id);
  assert.match(pkg.version, /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/);
  assert.ok(pkg.description?.trim() && pkg.license && pkg.main === 'Index.ets');
  assert.ok(pkg.author?.name && (pkg.author.url || pkg.author.email), id + ' missing author contact');
  assert.equal(new URL(pkg.repository).protocol, 'https:');
  assert.ok(pkg.homepage, id + ' missing homepage');
  const page = new URL(pkg.homepage);
  assert.equal(page.origin, 'https://hcompass.codelably.com');
  assert.match(page.pathname, /^\/(kits|harness)\/[\w-]+\.html$/);
  const readme = read(path.join(dir, 'README.md'));
  const changes = read(path.join(dir, 'CHANGELOG.md'));
  assert.ok(readme.includes(pkg.name) && readme.includes(pkg.homepage) && readme.includes('ohpm install ' + pkg.name),
    id + ' missing name, documentation or installation');
  const entry = changes.split(/^## /m).slice(1).find(section => section.startsWith(pkg.version + '\n'));
  assert.ok(entry && /^- \S/m.test(entry), id + ' missing current CHANGELOG entry');
  assert.ok(read(path.join(dir, 'LICENSE')).trim() && read(path.join(dir, pkg.main)).trim());
  for (const [, link] of readme.matchAll(/\]\(([^)]+)\)/g)) {
    if (/^(https:\/\/|#)/.test(link)) continue;
    const file = path.resolve(dir, link.split('#')[0]);
    assert.ok(file.startsWith(dir + path.sep) && fs.statSync(file).isFile(), id + ' broken HAR link ' + link);
  }
  for (const [key, value] of Object.entries(pkg.dependencies)) {
    if (key.startsWith('@codelably/')) {
      const target = kits.get(key);
      assert.ok(target, id + ' unknown Kit ' + key);
      assert.equal(value, manifest(target).version, id + ' must depend on the released version of ' + key);
      assert.equal(overrides[key], 'file:./kits/' + path.basename(target), 'Missing local override ' + key);
    } else if (key.endsWith('.so')) {
      const types = 'src/main/cpp/types/' + key.slice(0, -3);
      assert.equal(value, 'file:./' + types);
      const native = manifest(path.join(dir, types));
      assert.equal(native.name, key);
      assert.ok(fs.statSync(path.join(dir, types, native.types)).isFile());
    } else {
      assert.match(value, /^\d+\.\d+\.\d+$/, id + ' portable dependency ' + key);
    }
  }
  return pkg;
}

function inspectArchive(project, dir, pkg) {
  const id = path.basename(dir);
  const module = json(path.join(dir, 'src/main/module.json5')).module.name;
  const har = path.join(project, 'kits', id, 'build/default/outputs/default', module + '.har');
  const tar = (...args) => execFileSync('tar', args, { encoding: 'utf8', windowsHide: true, maxBuffer: 8 * 1024 * 1024 });
  const files = new Set(tar('-tf', har).trim().split(/\r?\n/));
  const extract = name => tar('-xOf', har, 'package/' + name).replaceAll('\r\n', '\n');
  const packed = JSON.parse(extract('oh-package.json5'));
  assert.equal(packed.metadata?.debug, false, 'Not Release ' + id);
  for (const key of Object.keys(pkg)) assert.deepEqual(packed[key], pkg[key], id + ' stale ' + key);
  for (const file of files) {
    assert.ok(file.startsWith('package/') && !file.includes('..') &&
      !/(?:^|\/)(?:signature|\.git|\.hcompass|oh_modules|node_modules|local\.properties|\.env)(?:\/|$)|\.(?:p12|p7b|pem|key|jks|log)$/i.test(file),
      id + ' unexpected file ' + file);
  }
  for (const name of ['README.md', 'CHANGELOG.md', 'LICENSE', pkg.main]) {
    assert.ok(extract(name) === read(path.join(dir, name)), id + ' stale ' + name);
  }
  for (const [, name] of extract('README.md').matchAll(/\]\(\.\/([^)#]+)(?:#[^)]*)?\)/g)) {
    assert.ok(files.has('package/' + name), id + ' link missing in archive ' + name);
  }
  for (const [key, value] of Object.entries(pkg.dependencies)) {
    if (!key.endsWith('.so')) continue;
    const types = value.slice('file:./'.length);
    const native = JSON.parse(extract(types + '/oh-package.json5'));
    assert.ok(files.has(path.posix.join('package', types, native.types)));
    const abis = json(path.join(dir, 'build-profile.json5')).buildOption.externalNativeOptions.abiFilters;
    for (const abi of abis) assert.ok(files.has('package/libs/' + abi + '/' + key), id + ' missing ABI ' + abi);
  }
  return createHash('sha256').update(fs.readFileSync(har)).digest('hex');
}

function check(project) {
  const dir = path.join(root, 'kits');
  const kits = new Map();
  for (const item of fs.readdirSync(dir, { withFileTypes: true })) {
    if (!item.isDirectory()) continue;
    const src = path.join(dir, item.name);
    const name = manifest(src).name;
    assert.ok(!kits.has(name), 'Duplicate package ' + name);
    kits.set(name, src);
  }
  const overrides = manifest(root).overrides ?? {};
  const pages = new Set();
  const intro = read(path.join(root, 'README.md'));
  assert.match(intro.slice(0, 500), /gitcode\.com\/codelably\/HCompass\/star\/new_badge\.svg/);
  for (const src of kits.values()) {
    const pkg = inspectSource(src, kits, overrides);
    assert.ok(!pages.has(pkg.homepage) && intro.includes(pkg.name), 'Check product entry for ' + pkg.name);
    pages.add(pkg.homepage);
    const hash = project ? inspectArchive(project, src, pkg) : '';
    console.log(pkg.name + '@' + pkg.version, hash || pkg.homepage);
  }
  assert.ok(kits.size);
  console.log('Checked ' + kits.size + (project ? ' Release HARs' : ' Kit source directories'));
}

if (require.main === module) {
  if (process.argv.length !== 2 && !(process.argv.length === 4 && process.argv[2] === '--archives')) {
    throw Error('Usage: node scripts/check-kits.cjs [--archives <build-project>]');
  }
  check(process.argv[3]);
}
module.exports = { inspectSource, check };
