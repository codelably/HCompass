// Node 24 直接执行去除类型的 ArkTS 实现。鸿蒙平台 API 由独立 HAP 编译复核。
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');

function load(kit, names, exports, imports = {}) {
  const source = names.map(name => fs.readFileSync(
    path.join(__dirname, '../kits', kit, name + '.ets'), 'utf8')
    .replace(/^import [^;]+;/gm, '').replace(/^export type \{[^;]+from [^;]+;/gm, '').replace(/^export /gm, '')).join('\n');
  return new Function(...Object.keys(imports),
    stripTypeScriptTypes(source, { mode: 'transform' }) + '\nreturn {' + exports + '};')(...Object.values(imports));
}

const cordis = load('cordis', ['EffectScope','Contracts','Cordis'].map(n=>'src/main/ets/'+n),
  'Cordis, ServiceKey');
const errors=load('harness-llm',['src/main/ets/HttpStatusError'],'HttpStatusError,contextOverflow');
const harness = load('harness',
  ['Artifacts','VersionStorage','WorkspaceData','TaskProgress','Catalog','Availability','BundleRun','Contracts','Signal','Store','RdbSessionStore','Summaries','SummaryAudit','Recovery','TurnRunner','Harness','HostSources'].map(n=>'src/main/ets/'+n),
  'RESULT_CAPACITY, RESULT_TTL, resultParts, documentPlace, compareOriginal, firstDifference, RdbVersionStorage, upgradeValue, projectRoot, readProjectManifest, projectRules, ruleBlock, visibleMessage, messageExcerpt, exportDialogue, queryDialogue, reviseTodos, progressItem, goalReady, affectedSteps, missedTriggers, checkPlugin, checkNative, checkService, checkStation, extensionReport, createSummaryPin, summaryPinStatus, summaryWarningCount, estimateTextTokens, parseCatalog, PluginProfile, Harness, HARNESS, HarnessPlugin, HostSourcesPlugin, ReplayProvider, MemoryStore, RdbSessionStore, TurnSignal, sessionKey', {...cordis,...errors});
const util = { TextDecoder: { create(encoding, options) {
  const decoder = new TextDecoder(encoding, options);
  return { decodeToString: (input, opts) => decoder.decode(input, opts) };
} } };
function clientWith(http) {
  // 分文件转译，同名的协议私有类型各自隔离。
  const kit='harness-llm';
  const sdk=(names, exports, deps={})=>load(kit,names.map(n=>'src/main/ets/'+n),exports,deps);
  const deps={util,...sdk(['EventStream'],'EventStream, Output',{util}),
    ...errors,...sdk(['HarmonyTransport'],'HarmonyTransport',{http,util,...errors})};
  for(const name of ['OpenAIChat','Anthropic','Responses','Gemini']) {
    Object.assign(deps,sdk([name],name,deps));
  }
  return {...deps,...sdk(['LLM'],'LLM, ModelRouter, RequestSignal',deps)};
}
const llm = clientWith({});
const mcp=load('harness',['src/main/ets/Remote','src/main/ets/McpClient'],'McpClient',{TurnSignal:harness.TurnSignal});
const agents=load('harness',['AgentSpace','AgentLinks','Operators','AgentTools','AgentHost'].map(n=>'src/main/ets/'+n),
  'AgentHost, AgentSpace, agentPreset, AgentLinks, OperatorClient, operatorEndpoint, LearnWeb, AgentSession, AgentPlugin', { ...cordis, ...harness, ...mcp });
module.exports = { load, clientWith, ...mcp, ...cordis, ...harness, ...llm, ...agents };
