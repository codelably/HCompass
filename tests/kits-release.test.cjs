const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { inspectSource } = require('../scripts/check-kits.cjs');

test('待发布的 Kit 必须有独立主页、当前版本说明和可在仓库外解析的依赖', t => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'hc-kit-'));
  t.after(() => fs.rmSync(temp, { recursive: true, force: true }));
  const dir = path.join(temp, 'harness');
  const llm = path.join(temp, 'harness-llm');
  fs.mkdirSync(dir);
  fs.mkdirSync(llm);
  const write = (name, text) => fs.writeFileSync(path.join(dir, name), text);
  const dependency = '@codelably/harness-llm';
  const kits = new Map([[dependency, llm]]);
  const overrides = { [dependency]: 'file:./kits/harness-llm' };
  fs.writeFileSync(path.join(llm, 'oh-package.json5'), JSON.stringify({ version: '1.0.0' }));
  const pkg = {
    name: '@codelably/harness', version: '1.0.0', main: 'Index.ets', description: 'test', license: 'MIT',
    author: { name: 'test', url: 'https://example.org' }, repository: 'https://example.org/harness',
    homepage: 'https://hcompass.codelably.com/harness/runtime.html', dependencies: { [dependency]: '1.0.0' }
  };
  const check = (changes = {}) => {
    write('oh-package.json5', JSON.stringify({ ...pkg, ...changes }));
    return inspectSource(dir, kits, overrides);
  };
  const readme = 'ohpm install ' + pkg.name + '\n[文档](' + pkg.homepage + ')\n';
  write('Index.ets', 'export const version = 1;');
  write('LICENSE', 'MIT');
  write('README.md', readme);
  write('CHANGELOG.md', '## 1.0.0\n\n- 首次发布\n');
  assert.deepEqual(check(), pkg);
  assert.throws(() => check({ homepage: undefined }), /homepage/);
  assert.throws(() => check({ author: { name: 'test' } }), /author contact/);
  assert.throws(() => check({ dependencies: { [dependency]: 'file:../harness-llm' } }), /released version/);
  assert.throws(() => check({ version: '1.0.1' }), /CHANGELOG/);
  write('CHANGELOG.md', '## 1.0.0\n\n## 0.1.0\n\n- 早期版本\n');
  assert.throws(() => check(), /CHANGELOG/);
  write('CHANGELOG.md', '## 1.0.0\n\n- 首次发布\n');
  write('README.md', readme + '[详情](../harness-llm/oh-package.json5)');
  assert.throws(() => check(), /broken HAR link/);
});
