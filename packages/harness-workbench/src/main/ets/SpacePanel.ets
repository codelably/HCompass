import { common } from '@kit.AbilityKit';
import { exportDocument, pickManifest } from './ProjectPicker';
import { IBestButton, IBestField, IBestFieldValueType, IBestIcon } from '@ibestservices/ibest-ui-v2';
import { ProjectRule, readProjectManifest, projectRoot } from '@codelably/harness';
import { HarnessIconButton } from '@codelably/harness-ui';
import { SpaceEntry, stationBinding } from './Spaces';
import { StationProject } from './ProjectStation';
import { Workspace } from './Workspace';

@ComponentV2
export struct SpacePanel {
  @Require @Param desk: Workspace;
  @Param stations: StationProject[] = [];
  @Event open: (id: string) => void = () => {};
  @Event history: () => void = () => {};
  @Event close: () => void = () => {};
  @Local private mode: string = '';
  @Local private name: string = '';
  @Local private root: string = '';
  @Local private station: string = '';
  @Local private content: string = '';
  @Local private note: string = '';
  @Local private confirm: boolean = false;
  @Local private path: string = '';
  @Local private limit: number = 1024;
  @Local private rules: ProjectRule[] = [];

  private show(mode: string): void {
    this.mode = mode;
    this.note = '';
    this.content = '';
    this.confirm = false;
    const current = this.desk.space();
    this.name = mode === 'edit' ? current?.name ?? '' : '';
    this.root = mode === 'edit' ? current?.root ?? '' : '';
    this.station = mode === 'edit' ? current?.station ?? '' : '';
    this.path = current?.root ?? '.';
    this.rules = [];
    if (mode === 'export') {
      try { this.content = this.desk.spaceManifest(); } catch (e) { this.note = '项目已更新，请重新打开。'; }
    }
    if (mode === 'rules') this.scan();
  }

  private async transfer(write: boolean): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      if (write) {
        if (!this.content || this.content !== this.desk.spaceManifest()) throw new Error('Changed');
        if (await exportDocument(ctx, 'project.json', this.content)) this.note = '清单已保存。';
      } else {
        const raw = await pickManifest(ctx);
        if (raw && this.mode === 'import') {
          readProjectManifest(raw);
          this.content = raw;
          this.save();
        }
      }
    } catch (e) { this.note = '无法读写清单，请检查文件、项目版本和格式。'; }
  }

  private scan(): void {
    try {
      this.rules = this.desk.previewRules(this.path.trim() || '.', this.limit);
      this.note = this.rules.length ? '' : '当前会话在此目录范围内没有 AGENTS.md。';
    } catch (e) { this.rules = []; this.note = '目录须位于项目根目录内。请核对项目和会话状态。'; }
  }

  private save(): void {
    if (!this.desk.canMove()) { this.note = '请先完成当前任务、审批，并处理草稿和本轮引用。'; return; }
    try {
      if (this.mode === 'import') {
        const data = readProjectManifest(this.content);
        this.name = data.name;
        this.root = data.root;
        this.mode = 'restore';
        this.note = '';
        return;
      }
      const editing = this.mode === 'edit';
      const folder = projectRoot(this.root.trim() || '.');
      if (editing && !this.confirm && (this.station !== this.desk.space()?.station || this.desk.space()?.root !== folder)) {
        this.confirm = true;
        this.note = '';
        return;
      }
      const entry = this.mode === 'restore' ? this.desk.importSpace(this.content, this.name) :
        this.desk.registerSpace(this.name, folder, this.station, editing);
      this.open(entry.id);
    } catch (e) {
      this.note = this.mode === 'import' ? '请粘贴有效的项目清单，不含凭据或其他字段。' :
        '请检查名称是否重复、目录格式及项目数量（最多 32 个）。其他窗口修改后请重开。';
    }
  }

  private hasRootRule(): boolean {
    const root = this.desk.space()?.root;
    return this.desk.names.includes(root === '.' ? 'AGENTS.md' : root + '/AGENTS.md');
  }

  private addRule(): void {
    try {
      const root = this.desk.space()?.root;
      if (!root || !this.content.trim()) throw new Error('Empty');
      this.desk.changeDocument(this.desk.chat.session, root === '.' ? 'AGENTS.md' : root + '/AGENTS.md', this.content);
      this.show('rules');
    } catch (e) { this.note = '未保存。请核对目录和内容，同名文件请在文件列表中管理。'; }
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  title(value: string) {
    Text(value).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  button(label: string, click: () => void, selected: boolean = false) {
    IBestButton({ text: label, plain: !selected, buttonSize: 'small', btnBorderRadius: 8,
      color: $r('app.color.wb_accent'), onBtnClick: click }).margin({ right: 8, bottom: 6 })
  }

  @Builder
  project(id: string, name: string, path: string) {
    Row({ space: 12 }) {
      IBestIcon({ name: 'orders-o', iconSize: 21, color: $r('app.color.wb_accent') })
      Column({ space: 4 }) {
        this.title(name)
        this.hint(path)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.desk.spaceId === id) {
        Text('当前').fontSize(13).fontColor($r('app.color.wb_accent'))
      } else { IBestIcon({ name: 'arrow', iconSize: 16, color: $r('app.color.wb_muted') }) }
    }.width('100%').padding(14).borderRadius(12).backgroundColor(this.desk.spaceId === id ?
      $r('app.color.wb_tint') : $r('app.color.wb_soft')).onClick(() => {
        if (this.desk.spaceId === id) this.close();
        else if (this.desk.canMove()) this.open(id);
        else this.note = '切换前请先完成任务，处理草稿、引用或审批。';
      })
  }

  @Builder
  overview() {
    this.title(this.desk.space()?.name ?? '默认工作区')
    this.hint('会话、记忆、文件副本、模型配置和任务随项目隔离。切换后原项目的周期任务暂停调度。')
    Flex({ wrap: FlexWrap.Wrap }) {
      this.button('消息检索', () => this.history())
      if (this.desk.spaceId) {
        this.button('项目指令', () => this.show('rules'))
        this.button('项目设置', () => this.show('edit'))
        this.button('导出清单', () => this.show('export'))
      }
    }
    Divider()
    Row() {
      this.title('切换项目')
      Blank()
      this.button('导入清单', () => this.show('import'))
      this.button('新建项目', () => this.show('create'), true)
    }.width('100%')
    this.project('', '默认工作区', '保留原有会话和宿主配置')
    ForEach(this.desk.spaces, (item: SpaceEntry) => {
      this.project(item.id, item.name, '根目录 · ' + item.root + (item.station ? '  ·  有工作站映射' : '  ·  本机项目'))
    }, (item: SpaceEntry) => item.id)
  }

  @Builder
  form() {
    if (this.mode === 'restore') {
      IBestField({ value: this.name, label: '项目名称', labelWidth: 82, maxlength: 40,
        onChange: (v: IBestFieldValueType) => { this.name = v.toString(); } })
      this.hint('副本根目录 · ' + this.root)
      this.hint('仅创建空白项目。请重新配置模型、导入文件并选择工作站。原项目和会话保持不变。')
    } else {
      IBestField({ value: this.name, label: '项目名称', labelWidth: 82, maxlength: 40, placeholder: '例如，产品手册',
        onChange: (v: IBestFieldValueType) => { this.name = v.toString(); this.confirm = false; } })
      IBestField({ value: this.root, label: '副本根目录', labelWidth: 82, maxlength: 180, placeholder: '默认 .  或 docs/guide',
        onChange: (v: IBestFieldValueType) => { this.root = v.toString(); this.confirm = false; } })
      this.hint('填写会话副本中的相对目录，限定项目指令的读取范围。不会访问设备上的原目录。')
      this.title('映射工作站')
      Flex({ wrap: FlexWrap.Wrap }) {
        IBestButton({ text: '仅本机', buttonSize: 'small', plain: !!this.station, color: $r('app.color.wb_accent'),
          btnBorderRadius: 8, onBtnClick: () => { this.station = ''; this.confirm = false; } })
          .margin({ right: 8, bottom: 6 })
        ForEach(this.stations, (entry: StationProject) => {
          this.button(entry.title, () => { this.station = stationBinding(entry); this.confirm = false; },
            this.station === stationBinding(entry))
        }, (entry: StationProject) => stationBinding(entry) + '/' + this.station)
      }
      if (!this.stations.length) { this.hint('当前宿主没有登记工作站。') }
      ForEach(this.stations, (entry: StationProject) => {
        if (this.station === stationBinding(entry)) { this.hint(entry.url + ' · 连接和执行需另行确认') }
      })
      if (this.confirm) {
        Text('根目录 ' + this.desk.space()?.root + ' → ' + (this.root.trim() || '.') +
          '。保存后重新载入项目，旧连接会断开，已有文件不会移动。').fontSize(14).lineHeight(22)
          .fontColor($r('app.color.wb_danger'))
      }
      if (this.mode === 'create') { this.hint('新项目独立配置模型，不继承原项目的文件和授权。') }
    }
    if (this.confirm) {
      this.button('确认更改', () => this.save(), true)
    } else {
      this.button(this.mode === 'edit' ? '保存设置' : this.mode === 'restore' ? '确认导入' : '创建并进入',
        () => this.save(), true)
    }
  }

  @Builder
  rulePage() {
    this.title('本轮项目指令')
    this.hint('只从当前会话副本读取，从项目根目录到目标目录逐层查找 AGENTS.md。请先核对内容。')
    IBestField({ value: this.path, label: '目标目录', labelWidth: 78, maxlength: 180,
      onChange: (v: IBestFieldValueType) => { if (this.path !== v.toString()) { this.path = v.toString(); this.rules = []; this.note = ''; } } })
    this.hint('指令预算 · 预计 Token')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach([256, 1024, 4096], (size: number) => {
        this.button(size.toString(), () => { this.limit = size; this.scan(); }, this.limit === size)
      }, (size: number) => size.toString() + '/' + this.limit)
      this.button('重新预览', () => this.scan())
    }
    if (!this.rules.length && !this.hasRootRule()) {
      this.button('新建根指令', () => this.show('write'))
    }
    ForEach(this.rules, (rule: ProjectRule) => {
      Column({ space: 8 }) {
        this.title(rule.path)
        Text((rule.included ? '将加入本轮' : '超出预算，已排除') + ' · 约 ' + rule.tokens + ' Token')
          .fontSize(14).fontColor(rule.included ? $r('app.color.wb_accent') : $r('app.color.wb_danger'))
        Text(rule.text).fontSize(14).lineHeight(22).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
      }.width('100%').alignItems(HorizontalAlign.Start).padding(14).borderRadius(10)
        .backgroundColor($r('app.color.wb_soft'))
    })
    if (this.rules.length) {
      this.hint('加入后仅附在下一条普通消息中，发送后会保留在本会话历史里。')
      this.button('加入本轮', () => {
        try {
          this.desk.applyRules(this.desk.chat.session, this.path.trim() || '.', this.limit, this.rules);
          this.close();
        } catch (e) { this.note = '没有可用的指令，或副本已变化，请重新预览。'; }
      }, true)
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 4 }) {
        HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
          if (this.mode) this.show(''); else this.close();
        } })
        Text(this.mode === 'create' ? '新建项目' : this.mode === 'edit' ? '项目设置' :
          this.mode === 'rules' ? '项目指令' : this.mode === 'write' ? '新建根指令' : this.mode === 'export' ?
          '导出清单' : this.mode ? '导入清单' : '项目空间').fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.wb_text')).layoutWeight(1)
      }.width('100%').height(52)
      if (this.note) { this.hint(this.note) }
      Scroll() {
        Column({ space: 16 }) {
          if (!this.mode) { this.overview() }
          else if (this.mode === 'rules') { this.rulePage() }
          else if (this.mode === 'export') {
            this.hint('长按或选中复制 JSON。清单只包含项目名称、相对根目录和格式版本。')
            this.button('保存 JSON', () => { this.transfer(true); }, true)
            Text(this.content).fontSize(15).lineHeight(23).copyOption(CopyOptions.LocalDevice)
              .fontColor($r('app.color.wb_text')).width('100%').padding(16).backgroundColor($r('app.color.wb_soft')).borderRadius(10)
          } else if (this.mode === 'import' || this.mode === 'write') {
            this.hint(this.mode === 'import' ? '从另一工作区复制项目清单，预览后创建独立项目。' :
              '在当前会话新建 ' + (this.desk.space()?.root ?? '.') + '/AGENTS.md 副本，不会写入原目录。')
            if (this.mode === 'import') { this.button('选择 JSON 文件', () => { this.transfer(false); }) }
            TextArea({ text: this.content, placeholder: this.mode === 'write' ? '填写本项目的写作或开发约定' : '粘贴项目清单 JSON' })
              .height(170).maxLength(this.mode === 'write' ? 4000 : 2048)
              .onChange((v: string) => { this.content = v; this.note = ''; })
            this.button(this.mode === 'write' ? '保存并预览' : '预览清单', () => {
              if (this.mode === 'write') this.addRule(); else this.save();
            }, true)
          } else { this.form() }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).align(Alignment.Top).width('100%')
    }.width('100%').height('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, bottom: 16 })
  }
}
