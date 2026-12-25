#!/usr/bin/env node
// 只复制源文件。新项目不继承签名、本地 SDK 路径和安装目录。
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(file, 'utf8');
const write = (file, text) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
};
const json = (file, value) => write(file, JSON.stringify(value, null, 2) + '\n');
const manifest = dir => JSON.parse(read(path.join(dir, 'oh-package.json5')).replace(/,\s*([}\]])/g, '$1'));
const ignore = new Set(['build', '.hvigor', 'oh_modules', 'node_modules', '.git', '.idea', 'BuildProfile.ets',
  'local.properties', 'oh-package-lock.json5', '.cxx', '.test', 'signature']);
function copy(src, dest, includeOperators = false) {
  fs.cpSync(src, dest, { recursive: true, filter: file =>
    (includeOperators || file !== path.join(root, 'tools', 'operators')) &&
    !ignore.has(path.basename(file)) && !fs.lstatSync(file).isSymbolicLink() &&
    !/\.(p12|p7b|pem|cer|jks|key|csr)$/i.test(file) });
}
function dependencies(dir) {
  return Object.entries(manifest(dir).dependencies ?? {}).filter(([, spec]) => spec.startsWith('file:'))
    .map(([name, spec]) => {
      const target = path.resolve(dir, spec.slice(5));
      // 本地 HAR 是构建产物，Native .so 的类型包随所在模块一起交付。
      if (target.endsWith('.har') && fs.statSync(target).isFile()) return null;
      const pkg = manifest(target);
      if (pkg.name !== name) throw Error('Dependency mismatch: ' + name);
      if (name.endsWith('.so') && path.dirname(target) === path.join(dir, 'src/main/cpp/types')) {
        if (!pkg.types || !fs.statSync(path.resolve(target, pkg.types)).isFile()) throw Error('Missing types: ' + name);
        return null;
      }
      return target;
    }).filter(Boolean);
}
function feature(base, id, kind) {
  if (!/^[a-z][a-z0-9_]*$/.test(id || '') || !['service', 'route'].includes(kind)) {
    throw Error('add <lowercase_id> [service|route]');
  }
  const name = id.charAt(0).toUpperCase() + id.slice(1);
  const dir = path.join(base, 'packages', id);
  const profile = path.join(base, 'build-profile.json5');
  const entry = path.join(base, 'entry');
  const main = path.join(entry, 'src/main/ets/entryability/EntryAbility.ets');
  const metadata = manifest(entry);
  const config = read(profile);
  const source = read(main);
  const anchor = '      const module = this.host.registry;';
  if (fs.existsSync(dir) || metadata.dependencies['@package/' + id] ||
      new RegExp('"name"\\s*:\\s*"' + id + '"').test(config)) throw Error('Already exists: ' + id);
  if ([...source.matchAll(/readonly moduleId:\s*string\s*=\s*["']([^"']+)/g)].some(m => m[1] === id)) throw Error('Duplicate module ID');
  if (!source.includes(anchor) || !/"modules"\s*:\s*\[/.test(config)) throw Error('Unrecognized project layout');
  const deps = { '@core/module': 'file:../../core/module' };
  if (kind === 'service') deps['@core/di'] = 'file:../../core/di';
  const file = path.join(dir, 'src/main/ets', name + 'Module.ets');
  const code = read(path.join(__dirname, 'templates', kind + '.ets.tpl'))
    .replaceAll('__NAME__', name).replaceAll('__ID__', id);
  write(file, code);
  write(path.join(dir, 'Index.ets'), `export { create${name}Module, ${name}Module } from './src/main/ets/${name}Module';\n`);
  write(path.join(dir, 'hvigorfile.ts'), "import { harTasks } from '@ohos/hvigor-ohos-plugin';\nexport default { system: harTasks, plugins: [] };\n");
  json(path.join(dir, 'build-profile.json5'), { apiType: 'stageMode', targets: [{ name: 'default' }] });
  json(path.join(dir, 'src/main/module.json5'), { module: { name: id, type: 'har', deviceTypes: ['phone', 'tablet', '2in1'] } });
  json(path.join(dir, 'oh-package.json5'), { name: '@package/' + id, version: '1.0.0', main: 'Index.ets', dependencies: deps });
  metadata.dependencies['@package/' + id] = 'file:../packages/' + id;
  json(path.join(entry, 'oh-package.json5'), metadata);
  write(profile, config.replace(/"modules"\s*:\s*\[/, m => m + '\n    ' + JSON.stringify({ name: id, srcPath: './packages/' + id }) + ','));
  write(main, `import { create${name}Module } from '@package/${id}';\n` +
    source.replace(anchor, anchor + `\n      module.register(create${name}Module());`));
}
function init(destination, preset, bundle) {
  const dest = path.resolve(destination);
  const relative = path.relative(root, dest).split(path.sep)[0];
  if (['tools', 'entry', 'core', 'kits', 'packages', 'shared', 'appscope', 'hvigor', 'signature', '.git'].includes(relative.toLowerCase())) {
    throw Error('Choose a directory outside the source trees');
  }
  if (fs.existsSync(dest)) throw Error('Choose a new directory: ' + dest);
  if (!['minimal', 'multi', 'full', 'no-demo', 'harness', 'harness-agent'].includes(preset)) throw Error('Unknown preset');
  if (!/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$/.test(bundle)) throw Error('Invalid bundleName');
  if (!fs.existsSync(path.join(root, 'packages/demo')) && ['full','no-demo'].includes(preset)) {
    throw Error('Use the full HCompass checkout to generate this preset');
  }
  const agent = preset === 'harness-agent';
  const harness = agent || preset === 'harness';
  if (harness && !fs.existsSync(path.join(root, 'packages/harness-workbench'))) {
    throw Error('The harness preset requires the HCompass workbench sources');
  }
  const tiny = harness || preset === 'minimal' || preset === 'multi';
  for (const item of ['AppScope', 'hvigor', 'hvigorfile.ts', 'oh-package.json5', '.gitignore', 'LICENSE', 'tools']) {
    copy(path.join(root, item), path.join(dest, item), harness);
  }
  // 仅保留目标模板需要的本地 Kit 映射。
  const project = manifest(dest);
  project.description = bundle;
  if (project.overrides) {
    for (const [name, spec] of Object.entries(project.overrides)) {
      const required = harness && ['@codelably/cordis', '@codelably/harness-llm'].includes(name);
      if (!required && typeof spec === 'string' && /^file:(?:\.\/)?kits\//.test(spec)) delete project.overrides[name];
    }
    if (!Object.keys(project.overrides).length) delete project.overrides;
  }
  json(path.join(dest, 'oh-package.json5'), project);
  const app = path.join(dest, 'AppScope/app.json5');
  // 新应用独立计版，避免继承示例应用的厂商和发布版本。
  const scope = JSON.parse(read(app));
  Object.assign(scope.app, { bundleName: bundle, vendor: 'example', versionCode: 1000000, versionName: '1.0.0' });
  json(app, scope);
  const modules = [];
  const selected = new Set();
  function include(src) {
    const rel = path.relative(root, src).replaceAll('\\', '/');
    const kit = harness && /^kits\/(cordis|harness|harness-llm|harness-computer|harness-ui)$/.test(rel);
    if (!kit && !/^(core|packages|shared)\/[\w-]+$/.test(rel)) throw Error('Invalid local module ' + rel);
    if (selected.has(rel)) return;
    selected.add(rel);
    const name = read(path.join(src, 'src/main/module.json5')).match(/"name"\s*:\s*"([^"]+)"/)[1];
    modules.push({ name, srcPath: './' + rel });
    copy(src, path.join(dest, rel));
    dependencies(src).forEach(include);
  }
  for (const name of preset === 'multi' ? ['entry', 'second'] : ['entry']) {
    const dir = path.join(dest, name);
    const origin = path.join(root, 'entry');
    modules.push({ name, srcPath: './' + name, targets: [{ name: 'default', applyToProducts: ['default'] }] });
    if (tiny) {
      for (const file of ['build-profile.json5', 'hvigorfile.ts', 'obfuscation-rules.txt', 'src/main/resources']) {
        copy(path.join(origin, file), path.join(dir, file));
      }
      include(path.join(root, 'core/module'));
      json(path.join(dir, 'oh-package.json5'), { name, version: '1.0.0', dependencies: {
        '@core/module': 'file:../core/module', '@core/di': 'file:../core/di', '@core/navigation': 'file:../core/navigation' } });
      const ability = name === 'entry' ? 'EntryAbility' : 'SecondAbility';
      const definition = { name: ability, srcEntry: './ets/entryability/EntryAbility.ets',
        exported: name === 'entry', icon: '$media:layered_image', label: '$string:EntryAbility_label',
        startWindowIcon: '$media:startIcon', startWindowBackground: '$color:start_window_background' };
      if (name === 'entry') definition.skills = [{ entities: ['entity.system.home'], actions: ['ohos.want.action.home'] }];
      json(path.join(dir, 'src/main/module.json5'), { module: { name, type: name === 'entry' ? 'entry' : 'feature',
        mainElement: ability, deviceTypes: ['phone','tablet','2in1'], deliveryWithInstall: true,
        installationFree: false, pages: '$profile:main_pages', abilities: [definition] } });
      const template = file => read(path.join(__dirname, 'templates', file + '.ets.tpl'));
      write(path.join(dir, 'src/main/ets/HostStore.ets'), template('store'));
      if (harness) {
        include(path.join(root, 'packages/harness-workbench'));
        for (const [scope, key] of [['AppScope', 'app_name'], ['entry/src/main', 'EntryAbility_label']]) {
          const file = path.join(dest, scope, 'resources/base/element/string.json');
          const labels = JSON.parse(read(file));
          const label = labels.string.find(row => row.name === key);
          if (label) label.value = 'Harness';
          if (scope === 'entry/src/main') labels.string.push(
            { name: 'pc_window_check', value: '在电脑使用中核对目标窗口、点击位置和滚动方向。' },
            { name: 'pc_calendar', value: '按任务查询、创建、修改或取消本应用的日程，核对时间和提醒。' });
          json(file, labels);
        }
        const meta = manifest(dir);
        if (agent) meta.dependencies['@codelably/harness'] = 'file:../kits/harness';
        meta.dependencies['@package/harness-workbench'] = 'file:../packages/harness-workbench';
        meta.dependencies['@ibestservices/ibest-ui-v2'] = manifest(path.join(root, 'kits/harness-ui')).dependencies['@ibestservices/ibest-ui-v2'];
        json(path.join(dir, 'oh-package.json5'), meta);
        const moduleFile = path.join(dir, 'src/main/module.json5');
        const config = JSON.parse(read(moduleFile));
        config.module.requestPermissions = [{ name: 'ohos.permission.INTERNET' }, { name: 'ohos.permission.PUBLISH_AGENT_REMINDER' },
          { name: 'ohos.permission.READ_CALENDAR', reason: '$string:pc_calendar',
            usedScene: { abilities: [ability], when: 'inuse' } },
          { name: 'ohos.permission.WRITE_CALENDAR', reason: '$string:pc_calendar',
            usedScene: { abilities: [ability], when: 'inuse' } },
          { name: 'ohos.permission.CUSTOM_SCREEN_CAPTURE', reason: '$string:pc_window_check',
            usedScene: { abilities: [ability], when: 'inuse' } }];
        if (agent) {
          require('./harness-agent.cjs')(config,
            (file, source) => write(path.join(dir, 'src/main/ets', file), source), template,
            card => json(path.join(dir, 'src/main/resources/base/profile/agent_config.json'), card));
        }
        json(moduleFile, config);
        write(path.join(dir, 'src/main/ets/entryability/EntryAbility.ets'), template('harness-ability'));
        if (!agent) write(path.join(dir, 'src/main/ets/view/EntryPage.ets'), template('harness-page'));
        continue;
      }
      write(path.join(dir, 'src/main/ets/entryability/EntryAbility.ets'),
        template('ability').replaceAll('__ABILITY__', ability).replaceAll('__ID__', name));
      const button = preset === 'multi' && name === 'entry' ?
        `Button('打开第二入口').onClick(() => {\n          const context = this.getUIContext().getHostContext() as common.UIAbilityContext;\n          context.startAbility({ bundleName: context.abilityInfo.bundleName, moduleName: 'second', abilityName: 'SecondAbility' });\n        })` : '';
      write(path.join(dir, 'src/main/ets/view/EntryPage.ets'), template('page').replace('__BUTTON__', button));
      // 两个入口使用同一个页面模板，各自传入自己的宿主。
    } else {
      copy(origin, dir);
      const meta = manifest(origin);
      if (preset === 'no-demo') {
        delete meta.dependencies['@package/demo'];
        const main = path.join(dir, 'src/main/ets/entryability/EntryAbility.ets');
        write(main, read(main).replace(/^.*createDemoModule.*\n/gm, ''));
        json(path.join(dir, 'oh-package.json5'), meta);
      }
      dependencies(origin).filter(src => preset !== 'no-demo' || manifest(src).name !== '@package/demo').forEach(include);
    }
  }
  const targetSdkVersion = agent ? '6.1.1(24)' : '6.1.0(23)';
  json(path.join(dest, 'build-profile.json5'), { app: { products: [{ name: 'default', targetSdkVersion,
    compatibleSdkVersion: targetSdkVersion, runtimeOS: 'HarmonyOS', buildOption: { strictMode: {
      caseSensitiveCheck: true, useNormalizedOHMUrl: true } } }], buildModeSet: [{ name: 'debug' }, { name: 'release' }] }, modules });
  check(dest);
}
function check(base) {
  const config = read(path.join(base, 'build-profile.json5'));
  const dirs = [...config.matchAll(/"srcPath"\s*:\s*"([^"]+)"/g)].map(m => path.resolve(base, m[1]));
  const names = new Set();
  if (!dirs.length) throw Error('No modules');
  for (const dir of dirs) {
    const name = manifest(dir).name;
    if (names.has(name)) throw Error('Duplicate package ' + name);
    names.add(name);
    for (const dep of dependencies(dir)) {
      if (!dirs.includes(dep)) throw Error('Missing build module ' + dep);
    }
  }
  console.log('Checked ' + names.size + ' packages in ' + base);
}
const [command, target, option, bundle] = process.argv.slice(2);
if (command === 'init' && target) init(target, option || 'minimal', bundle || 'com.example.hcompass');
else if (command === 'add') feature(root, target, option || 'service');
else if (command === 'check') check(root);
else throw Error('init <new-dir> [minimal|multi|full|no-demo|harness|harness-agent] [bundle] | add <id> [service|route] | check');
