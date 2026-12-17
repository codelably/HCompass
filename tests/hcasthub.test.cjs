// 运行真实 ArkTS 封装，仅替换设备侧的 N-API。
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { stripTypeScriptTypes } = require('node:module');
const { readFileSync } = require('node:fs');
const path = require('node:path');

const source = readFileSync(path.join(__dirname, '../kits/hcasthub/Index.ets'), 'utf8')
  .replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
const create = new Function('nativeSink', stripTypeScriptTypes(source, { mode: 'transform' }) + '\nreturn HCastHubSink;');

function setup(native = {}) {
  const states = [], sessions = [], events = [], callbacks = [];
  const Sink = create({
    async start(surface, dir, name, callback) {
      assert.deepEqual([surface, dir, name], ['42', '/data', '客厅']);
      callbacks.push(callback);
    },
    async stop() {},
    disconnect: () => true,
    ...native
  });
  const sink = new Sink({ filesDir: '/data' }, { receiverName: ' 客厅 ' }, {
    onServiceStateChanged: state => states.push(state),
    onSessionChanged: info => sessions.push(info),
    onVideoSizeChanged: (_, size) => events.push(size),
    onVolumeChanged: (_, volume) => events.push(volume),
    onError: error => events.push(error.stage)
  });
  return { sink, states, sessions, events, callbacks };
}

test('HCastHub：Surface 校验、网络恢复和停止后重启', async () => {
  const { sink, states, callbacks } = setup();
  await assert.rejects(sink.start());
  for (const id of ['', '0', '-1', '2x']) assert.throws(() => sink.presetSurface(id));
  sink.presetSurface('42');
  await Promise.all([sink.start(), sink.start()]);
  assert.equal(callbacks.length, 1);
  assert.throws(() => sink.presetSurface('42'));
  callbacks[0]('network', '', 1);
  callbacks[0]('network', '', 0);
  await sink.stop();
  await sink.start();
  callbacks[0]('network', '', 1);
  assert.deepEqual(states, ['starting', 'waitingForNetwork', 'ready', 'waitingForNetwork',
    'stopping', 'stopped', 'starting', 'waitingForNetwork']);
  await sink.release();
});

test('HCastHub：只处理当前会话，断开后仍可接收，释放后忽略旧回调', async () => {
  const { sink, sessions, callbacks, events } = setup();
  sink.presetSurface('42');
  await sink.start();
  const [send] = callbacks;
  send('network', '', 1);
  send('connecting', '1');
  send('playing', '1');
  send('size', '1', 1920, 1080);
  send('volume', '1', -30);
  send('audioError', '1', 7);
  await assert.rejects(sink.disconnect('0'));
  const done = sink.disconnect('1');
  await assert.rejects(sink.disconnect('1'));
  send('disconnected', '1', 1);
  await done;
  send('connecting', '2');
  send('videoError', '1', 3);
  assert.deepEqual(events, [{ width: 1920, height: 1080 }, { decibels: -30, muted: true }, 'audio']);
  assert.equal(sessions[2].reason, 'receiverEnded');
  await sink.release();
  send('connecting', '3');
  assert.deepEqual(sessions.map(s => s.state), ['connecting', 'playing', 'disconnected', 'connecting', 'disconnected']);
  assert.throws(() => sink.presetSurface('42'));
  await assert.rejects(sink.start());
});

test('HCastHub：启动失败可重试，启动中离开只清理一次', async () => {
  let attempts = 0, stopped = 0;
  const { sink, states } = setup({
    async start(surface, dir, name, callback) {
      if (++attempts === 1) throw Error('busy');
      callback('network', '', 1);
    },
    async stop() { stopped++; }
  });
  sink.presetSurface('42');
  await assert.rejects(sink.start(), /busy/);
  await Promise.all([sink.start(), sink.release(), sink.release()]);
  assert.equal(stopped, 1);
  assert.deepEqual(states, ['starting', 'stopped', 'starting', 'ready', 'stopping', 'stopped', 'released']);
});
