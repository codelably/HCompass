// 在已审阅的上游检出目录中执行。Node 适配测试不替代 ArkTS 编译或设备测试。
const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const { runInNewContext } = require('node:vm');

// Joker-x-dev/HarmonyKit @ f97197c。只执行无平台依赖的 Id 模型。
const source = readFileSync('core/model/src/main/ets/common/Id.ets', 'utf8')
  .replace('export class', 'class');
const code = stripTypeScriptTypes(source);
test('默认 ID', () => assert.equal(runInNewContext(code + '\nnew Id().id', {}, { timeout: 1000 }), 0));
test('显式 ID', () => assert.equal(runInNewContext(code + '\nnew Id(42).id', {}, { timeout: 1000 }), 42));
test('公共导出', () => assert.match(readFileSync('core/model/Index.ets', 'utf8'), /export \{ Id \}/));
