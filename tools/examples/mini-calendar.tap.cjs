// 在已审阅的上游检出目录中执行。Node 适配测试不替代 ArkTS 编译或设备测试。
const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const { runInNewContext } = require('node:vm');

// HarmonyOS-Next/mini-calendar @ 3496cd2。显式替代两个设备接口和 px2vp。
const source = readFileSync('src/main/ets/utils/index.ets', 'utf8')
  .replace(/^import .*$/gm, '').replace('export const', 'const');
const code = stripTypeScriptTypes(source) + '\nvp2vp(100)';
for (const [deviceType, width, density, expected] of [
  ['tablet', 1800, 2, 100], ['phone', 1500, 2, 200], ['phone', 1125, 3, 100]
]) {
  test(deviceType + ' ' + width, () => {
    const value = runInNewContext(code, {
      display: { getDefaultDisplaySync: () => ({ width }) },
      deviceInfo: { deviceType }, px2vp: pixels => pixels / density
    }, { timeout: 1000 });
    assert.equal(value, expected);
  });
}
