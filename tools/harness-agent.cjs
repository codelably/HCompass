// 单独的 API 24 Stage 宿主。只在生成新工程时使用，不改现有应用的签名或系统入口。
module.exports = function agentHost(config, writeSource, template, writeProfile) {
  const name = 'HarnessAgent';
  config.module.extensionAbilities = [{
    name, type: 'agent', srcEntry: './ets/agent/HarnessAgent.ets', exported: true,
    icon: '$media:layered_image', description: '本机笔记整理',
    metadata: [{ name: 'ohos.extension.agent', resource: '$profile:agent_config' }]
  }];
  const card = {
    agentId: 'hcompass_notes', name: 'Harness 笔记整理', version: '1.0.0', category: 'productivity',
    description: '将提供的纯文本拆分为去重的笔记要点，仅在本机执行。',
    iconUrl: '$media:layered_image', defaultInputModes: ['text/plain'], defaultOutputModes: ['text/plain'],
    skills: [{ id: 'notes.outline', name: '笔记整理', description: '拆分和去重文本', tags: ['notes'],
      examples: ['整理记录：评审；评审；发布'] }]
  };
  writeProfile({ agentCards: [card] });
  for (const file of ['AgentAccess','HarnessAgent','NotesChannel','AgentPanel']) {
    writeSource('agent/' + file + '.ets', template(file));
  }
  const source = template('harness-page');
  const page = source
    .replace('@Local private active:', '@Local private panel: boolean = false;\n  @Local private active:')
    .replace(/HarnessWorkbench\(\{[^{}]*\}\)/, `Column() {
        if (this.panel) {
          AgentPanel({ activePage: this.active, exitPanel: () => { this.panel = false; } })
        }
        HarnessWorkbench({ visiblePage: this.active && !this.panel, showAgent: true, bindBack: this.bindBack,
          openAgent: () => { this.panel = true; } }).layoutWeight(1)
          .visibility(this.panel ? Visibility.None : Visibility.Visible)
      }.height('100%').width('100%')`);
  if (!page.includes('AgentPanel({') || !page.includes('@Local private panel:')) {
    throw Error('Harness agent entry is missing from the generated page');
  }
  writeSource('view/EntryPage.ets', "import { AgentPanel } from '../agent/AgentPanel';\n" + page);
};
