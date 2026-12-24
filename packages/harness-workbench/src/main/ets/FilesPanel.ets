import { ViewTabs } from './WorkbenchViews';
import { ActivityLog } from './RunReport';
import { MemoryPanel } from './MemoryPanel';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { ArtifactVersion, DeliveryReceipt } from '@codelably/harness';
import { ReferenceHit } from './References';
import { OriginalReview, reviewOriginal, writeOriginal, sourceLink, saveCopy } from './ProjectPicker';
import { ProjectPanel } from './ProjectPanel';
import { docxText, pdfText } from './DocumentReader';
import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { SummaryPanel } from './SummaryPanel';
import { IBestButton, IBestSwitch } from '@ibestservices/ibest-ui-v2';
import { HarnessCodeBlock, HarnessIconButton, HarnessMarkdown } from '@codelably/harness-ui';
import { Workspace } from './Workspace';
import { DocumentText, SourceLink, validName } from './SessionTools';

interface PickedText extends DocumentText {
  link?: SourceLink;
}

async function pickDocument(context: common.UIAbilityContext): Promise<PickedText | undefined> {
  const docs = new picker.DocumentViewPicker(context);
  const selected = await docs.select({ maxSelectNumber: 1, fileSuffixFilters: ['文档|.txt,.md,.csv,.json,.log,.docx,.pdf'] });
  if (!selected.length) return undefined;
  const file = await fileIo.open(selected[0], fileIo.OpenMode.READ_ONLY | fileIo.OpenMode.NOFOLLOW);
  try {
    const size = (await fileIo.stat(file.fd)).size;
    const word = /\.docx$/i.test(file.name);
    const pdf = /\.pdf$/i.test(file.name);
    const name = word || pdf ? file.name + '.txt' : file.name;
    if (size < 1 || size > (word || pdf ? 4194304 : 65536) || !validName(name)) throw new Error('Invalid file');
    const buffer = new ArrayBuffer(size);
    if (await fileIo.read(file.fd, buffer) !== size) throw new Error('Incomplete file');
    if (word) return { name, text: await docxText(buffer) };
    if (pdf) return { name, text: await pdfText(buffer, context.cacheDir) };
    return { name, link: sourceLink(selected[0], buffer), text: util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(buffer)) };
  } finally { await fileIo.close(file); }
}

@ComponentV2
export struct FilesPanel {
  @Require @Param desk: Workspace;
  @Event exitPage: () => void = () => {};
  @Local private note: string = '';
  @Local private section: number = 0;
  private content: Scroller = new Scroller();
  @Local private name: string = '';
  @Local private body: string = '';
  @Local private goal: string = '';
  @Local private memo: string = '';
  @Local private summaries: boolean = false;
  @Local private library: boolean = false;
  @Local private project: boolean = false;
  @Local private busy: boolean = false;
  @Local private previous: string = '';
  @Local private restoring: boolean = false;
  @Local private deleting: boolean = false;

  @Local private version?: ArtifactVersion;
  @Local private mode: string = '';
  @Local private original?: OriginalReview;
  @Local private query: string = '';
  @Local private hit?: ReferenceHit;
  @Local private edit: string = '';
  @Local private receipts: DeliveryReceipt[] = [];
  private session: string = '';
  private live: boolean = false;

  aboutToDisappear(): void { this.live = false; this.original = undefined; }
  aboutToAppear(): void {
    this.live = true;
    this.session = this.desk.chat.session;
    this.memo = this.desk.memory;
    this.goal = this.desk.goal;
  }

  private async attach(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    const session = this.desk.chat.session;
    this.note = '';
    try {
      const docs = new picker.DocumentViewPicker(this.getUIContext().getHostContext() as common.UIAbilityContext);
      const selected = await docs.select({ maxSelectNumber: 1, fileSuffixFilters: ['图片|.jpg,.jpeg,.png'] });
      if (!selected.length) return;
      const file = await fileIo.open(selected[0], fileIo.OpenMode.READ_ONLY);
      try {
        const size = (await fileIo.stat(file.fd)).size;
        if (size < 12 || size > 1048576) throw new Error('Unsupported image');
        const data = new ArrayBuffer(size);
        if (await fileIo.read(file.fd, data) !== size) throw new Error('Incomplete image');
        const bytes = new Uint8Array(data);
        const header = new DataView(data);
        const png = header.getUint32(0) === 0x89504e47 && header.getUint32(4) === 0x0d0a1a0a;
        if (!png && (header.getUint16(0) !== 0xffd8 || bytes[2] !== 0xff)) throw new Error('Invalid image');
        const prefix = png ? 'data:image/png;base64,' : 'data:image/jpeg;base64,';
        this.desk.attachImage(session, file.name, prefix + new util.Base64Helper().encodeToStringSync(bytes));
        this.exitPage();
      } finally { await fileIo.close(file); }
    } catch (err) { this.note = '请选择不超过 1 MiB 的 PNG 或 JPEG 图片。'; }
    finally { this.busy = false; }
  }

  private checked(): ArtifactVersion {
    if (!this.live || !this.version) throw new Error('Closed');
    this.desk.checkArtifact(this.session, this.version);
    return this.version;
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async importFile(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.note = '';
    try {
      const doc = await pickDocument(this.context());
      if (!doc || !this.live) return;
      const names = this.desk.names;
      const name = this.desk.importCopy(this.session, doc, doc.link);
      this.preview(name);
      this.note = names.includes(name) ? '已打开同一来源的相同副本' : name === doc.name ?
        '已导入本会话，尚未发送给模型' : '重名文件已保留，新副本为 ' + name;
    } catch (error) {
      this.note = (error as Error).message === 'PDF unavailable' ? '本设备缺少 PDF 服务，请选择 TXT 或 DOCX 副本。' :
        (error as Error).message === 'No PDF text layer' ? '未找到文字层，请先对扫描件进行文字识别。' :
          '未导入。请检查文件名、格式、大小和剩余容量。';
    } finally { this.busy = false; }
  }

  private preview(name: string): void {
    this.deleting = false;
    this.restoring = false;
    this.mode = '';
    this.original = undefined;
    this.query = '';
    this.hit = undefined;
    this.previous = this.desk.previousDocument(name);
    this.note = '';
    try {
      this.version = name ? this.desk.artifact(this.session, name) : undefined;
      this.receipts = name ? this.desk.deliveryHistory(this.session, name) : [];
      this.body = this.desk.readDocument(name);
      this.name = name;
      this.content.scrollEdge(Edge.Top);
    } catch (error) { this.note = '无法读取此文件'; }
  }

  private locate(): void {
    try {
      this.note = '';
      this.hit = this.desk.locateCopy(this.session, this.checked(), this.query, (this.hit?.focus ?? -1) + 1);
      if (!this.hit) this.note = '未找到该文本，请检查提取内容或更换关键词。';
    } catch (err) { this.note = '副本有变化，请重新打开。'; }
  }

  private async compare(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.note = '';
    try {
      const version = this.checked();
      this.original = await reviewOriginal(this.context(), version, this.body);
      this.checked();
      if (this.original) this.mode = 'review';
    } catch (err) {
      this.original = undefined;
      this.note = '原件不可读或副本已变化。请重新授权 64 KiB 内的原文件，或另存副本。';
    } finally { this.busy = false; }
  }

  private async deliver(action: string): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.note = '';
    let target = '';
    try {
      const version = this.checked();
      const approved = Date.now();
      if (action === '另存') {
        target = await saveCopy(this.context(), version.name, this.body, () => { this.checked(); }, version.original);
      } else if (action === '写回' && this.mode === 'review' && this.original?.allowed) {
        target = writeOriginal(this.original.uri, version, this.body);
      } else if (action === '分享面板' && this.mode === 'share') {
        const data = new systemShare.SharedData({ utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT, content: this.body });
        const controller = new systemShare.ShareController(data);
        await controller.show(this.context(), { selectionMode: systemShare.SelectionMode.SINGLE });
        target = '系统分享 · 仅正文';
      }
      if (!target) return;
      this.desk.recordDelivery(this.session, version, action, target, approved);
      this.preview(this.name);
      this.note = action === '分享面板' ? '已打开系统分享，无法判断是否发送。' : '已' + action + ' · ' + target;
    } catch (err) {
      const reason = (err as Error).message;
      this.note = target ? '操作已完成，但记录未保存，请核对目标。' :
        reason === 'Check original' ? '写入后校验失败，恢复未确认，请立即检查原件。' :
        reason === 'Restored' ? '写入失败，已恢复原件。' :
        reason === 'Original changed' ? '原件已变化，已阻止写回。' :
        action === '写回' ? '未完成写回。请核对权限、文件占用和版本，或另存副本。' :
        action === '另存' ? '另存未完成，请选择新文件并核对目标。' : '分享未完成，请检查系统分享支持和正文长度。';
    } finally {
      this.busy = false;
      this.mode = '';
      this.original = undefined;
    }
  }

  private async toggle(delegate: boolean): Promise<void> {
    try {
      if (delegate) await this.desk.enableDelegate(!this.desk.delegateEnabled);
      else await this.desk.enableFiles(!this.desk.filesEnabled);
    } catch (err) { this.note = '工具切换失败，请重试。'; }
  }

  private draft(text: string): void {
    const value = (this.desk.chat.draft + '\n' + text).trim();
    if (value.length > 30000) { this.note = '草稿过长，请先精简。'; return; }
    this.desk.chat.draft = value;
    this.exitPage();
  }

  @Builder
  heading(title: string) {
    Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text'))
  }

  @Builder
  hint(value: string) {
    Text(value).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
  }

  @Builder
  action(label: string, click: () => void) {
    IBestButton({ text: label, plain: true, btnBorderRadius: 8, buttonSize: 'small', color: $r('app.color.wb_action'),
      disabled: this.busy || !this.desk.ready, onBtnClick: click })
  }

  @Builder
  feature(title: string, delegate: boolean) {
    Row() {
      this.heading(title)
      Blank()
      IBestSwitch({ value: delegate ? this.desk.delegateEnabled : this.desk.filesEnabled, switchSize: 21,
        activeColor: $r('app.color.wb_action'), disabled: !this.desk.ready || this.busy || !this.desk.toolsSupported,
        onChange: () => { this.toggle(delegate); } })
    }.width('100%')
  }

  @Builder
  files() {
    if (this.section === 0) {
      if (this.desk.visionAvailable && !this.desk.selected) {
        this.action('附加图片', () => { this.attach(); })
        this.hint('PNG / JPEG ≤ 1 MiB。请先确认模型支持视觉输入。发送前需确认，图片不写入会话历史。')
      }
      this.feature('文件与只读命令', false)
      this.hint(this.desk.permission === 'sessionRead' ? '当前会话已允许列出、读取与检索副本。写入和命令仍需确认。' :
        this.desk.permission === 'readOnly' ? '模型只能申请列出、读取或检索副本。每次仍需确认。' :
          '仅限当前会话。读取、检索、新建、修改和只读命令都需逐次确认。不会运行系统 Shell。')
      Row({ space: 10 }) {
        this.action('导入文档', () => { this.importFile(); })
        if (this.desk.lastAnswer) {
          this.action('保存回答', () => {
            try { this.preview(this.desk.saveAnswer(this.session)); this.note = '已打开最近回答的 Markdown 副本'; }
            catch (err) { this.note = '保存失败，请核对回答、已有修改和剩余容量。'; }
          })
        }
        if (this.desk.filesEnabled && !this.desk.selected) {
          this.action('列出文件', () => this.draft('列出文件'))
          if (this.desk.permission !== 'readOnly' && !this.desk.destination && !this.desk.names.includes('review.md')) {
            this.action('新建示例', () => this.draft('新建示例文件'))
          }
        }
      }
      if (this.desk.permission !== 'readOnly' && this.desk.filesEnabled && !this.desk.destination && !this.desk.selected && !this.desk.names.includes('checks.md')) {
        this.action('演示长检索', () => this.draft('演示长检索'))
      }
      if (this.desk.selected) { this.hint('请退出当前扩展，再在普通会话使用文件工具。') }
      this.hint('UTF-8 · TXT / MD / JSON / CSV / LOG · 单个 64 KiB 以内 · ' + this.desk.names.length + ' / 20')
      this.hint('PDF / DOCX ≤ 4 MiB，提取为 .txt 副本，最多 65536 字。扫描件请先识别文字。')
      ForEach(this.desk.names, (item: string) => {
        Row() {
          Text(item).fontColor($r('app.color.wb_text')).fontSize(15).layoutWeight(1)
          Text('预览').fontSize(14).fontColor($r('app.color.wb_accent'))
        }.width('100%').padding(14).backgroundColor($r('app.color.wb_soft')).borderRadius(9)
          .onClick(() => this.preview(item))
      }, (item: string) => item)
    } else if (this.section === 1) {
      if (this.desk.destination) {
        this.heading('会话目标')
        this.hint('保存后会随本会话的普通文本请求发给当前模型，压缩后继续生效。更换模型后不会主动共享，已发送的目标仍在历史中。')
        TextArea({ text: this.goal, placeholder: '填写本会话需要持续跟进的目标' }).maxLength(600).height(80)
          .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
          .onChange((value: string) => { this.goal = value; })
        Row({ space: 10 }) {
          this.action('保存目标', () => {
            try { this.desk.setGoal(this.goal); this.note = this.desk.goal ? '目标已保存' : '已结束目标'; }
            catch (err) { this.note = '保存失败'; }
          })
          if (this.desk.goal) {
            this.action('结束目标', () => {
              try { this.desk.setGoal(''); this.goal = ''; this.note = '已结束目标'; }
              catch (err) { this.note = '结束失败'; }
            })
          }
        }
        Divider()
      }
      this.heading('工作区记忆')
      this.hint('保存在本机，切换会话后仍可使用。只有加入草稿并发送才会交给模型。保存会替换旧内容，清空后保存可删除。')
      TextArea({ text: this.memo, placeholder: '输入偏好或编辑交接摘要…' }).maxLength(4000).height(108)
        .fontSize(15).fontColor($r('app.color.wb_text')).backgroundColor($r('app.color.wb_soft'))
        .onChange((value: string) => { this.memo = value; })
      Row({ space: 10 }) {
        this.action('保存记忆', () => {
          try { this.desk.saveMemory(this.memo); this.note = this.desk.memory ? '已保存在本机' : '已清除记忆'; }
          catch (err) { this.note = '记忆未保存'; }
        })
        if (this.memo.trim()) { this.action('加入草稿', () => this.draft('参考资料（仅作背景）\n' + this.memo.trim())) }
        if (this.desk.lastAnswer) { this.action('取上条回复', () => {
          this.memo = this.desk.lastAnswer.slice(0, 4000);
          this.note = '已取前 4000 字，请核对后保存';
        }) }
      }
    } else if (this.section === 2) {
      if (!this.desk.selected) {
        Row({ space: 12 }) {
          this.heading('会话摘要')
          Blank()
          this.action('分段摘要与版本', () => { this.summaries = true; })
        }.width('100%')
        Divider()
      }
      if (this.desk.destination) {
        Row() {
          this.heading('自动压缩历史')
          Blank()
          IBestSwitch({ value: this.desk.autoSummary, switchSize: 21, activeColor: $r('app.color.wb_action'),
            onChange: () => { this.desk.autoSummary = !this.desk.autoSummary; } })
        }.width('100%')
        this.hint('普通文本对话超过历史窗口时，先额外请求一次模型摘要。失败时保留草稿。')
      }
      if (this.desk.lastAnswer && this.desk.destination && !this.desk.selected) {
        this.hint('发送 /summary 将用模型摘要替代后续请求中的早期对话。保留原文，不调用工具。')
        this.action('准备压缩会话', () => {
          if (this.desk.chat.draft.trim()) this.note = '请先处理现有草稿';
          else this.draft('/summary');
        })
      }
      ActivityLog({ desk: this.desk })
      if (this.desk.tokens > 0) { this.hint('本会话模型已上报 ' + this.desk.tokens + ' Token') }
    } else {
      if (this.desk.toolsSupported) {
        this.feature('委派独立子任务', true)
        if (this.desk.destination) {
          this.hint('开启后可在「任务进度」发起目标验收。最多 4 个子任务，2 个并行。仅发送获批文本与指定前序结果。会额外计费，步骤和结果保存在本机。')
        } else {
          this.hint('打开后可在会话的「任务进度」体验并行会审、动态规划或目标验收，或在下方选择发布检查示例。')
          if (this.desk.delegateEnabled && !this.desk.selected) {
            this.action('演示发布检查', () => this.draft('演示发布检查'))
          }
        }
      }
      if (!this.desk.toolsSupported) { this.hint('当前模型不支持工具调用。') }
    }
  }

  @Builder
  provenance() {
    if (this.version) {
      Column({ space: 8 }) {
        Text(this.version.step).fontWeight(FontWeight.Medium).fontSize(14).fontColor($r('app.color.wb_text'))
        Text('副本 ' + this.version.id.slice(0, 8) + '  ·  版本 ' + this.version.digest.slice(0, 12) + '  ·  ' + this.body.length + ' 字')
          .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
        ForEach(this.version.sources, (label: string) => { this.hint('引用 · ' + label) })
        if (this.version.original) {
          Text('原件基线 ' + this.version.baseline.slice(0, 12) + ' · 核对时重新选择原件')
            .fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted'))
        } else if (/\.(docx|pdf)\.txt$/i.test(this.name)) {
          this.hint('仅提取文字。页码或段落以副本为准，缺字、图表及排版请核对原件。')
        }
      }.width('100%').padding(12).alignItems(HorizontalAlign.Start).borderRadius(10).backgroundColor($r('app.color.wb_soft'))
      if (this.mode === 'edit') {
        TextArea({ text: this.edit }).height(186).maxLength(65536).fontSize(15).onChange((s: string) => { this.edit = s; })
        Row({ space: 8 }) {
          this.action('取消', () => { this.mode = ''; })
          this.action('保存副本', () => {
            try { this.desk.reviseCopy(this.session, this.checked(), this.edit); this.preview(this.name); this.note = '已更新副本，原件未改动'; }
            catch (err) { this.note = '保存失败，请检查版本和修改内容。'; }
          })
        }
      } else if (this.mode === 'review' && this.original) {
        Text(this.original.detail).fontColor($r('app.color.wb_text')).fontSize(14).lineHeight(22)
        Row({ space: 8 }) {
          this.action('取消', () => { this.original = undefined; this.mode = ''; })
          if (this.original.allowed) { this.action('确认写回', () => { this.deliver('写回'); }) }
          this.action('另存副本', () => { this.deliver('另存'); })
        }
      } else if (this.mode === 'share') {
        this.hint('将全部 ' + this.body.length + ' 字符的纯文本交给系统分享面板。不会额外附带来源、会话或审批记录。由你选择接收方。')
        Row({ space: 8 }) {
          this.action('取消', () => { this.mode = ''; })
          this.action('打开系统分享', () => { this.deliver('分享面板'); })
        }
      } else if (this.mode === 'revoke') {
        this.hint('解除后保留本地副本，旧引用和写回入口失效。已发送的内容不会撤回。')
        Row({ space: 8 }) {
          this.action('取消', () => { this.mode = ''; })
          this.action('确认解除', () => {
            try { this.desk.revokeSource(this.session, this.checked()); this.preview(this.name); this.note = '已解除原件关联'; }
            catch (err) { this.note = '来源已变化，请重新打开。'; }
          })
        }
      } else if (this.mode === 'history') {
        this.action('收起记录', () => { this.mode = ''; })
        ForEach(this.receipts, (r: DeliveryReceipt) => {
          Column({ space: 6 }) {
            Text(r.action + ' · ' + r.target).fontColor($r('app.color.wb_text')).fontSize(15)
            this.hint('确认于 ' + new Date(r.approved).toLocaleString() + ' · ' + r.version.step)
            this.hint('副本 ' + r.version.digest.slice(0, 12) + (r.version.baseline ? ' · 原件 ' + r.version.baseline.slice(0, 12) : ''))
            ForEach(r.version.sources, (s: string) => { this.hint('引用 · ' + s) })
            if (r.action === '分享面板') { this.hint('仅记录面板已打开，发送结果未知。') }
          }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(10).backgroundColor($r('app.color.wb_soft'))
        })
      } else if (!this.deleting && !this.restoring) {
        Row({ space: 8 }) {
          TextInput({ placeholder: '在副本中查找', text: this.query }).maxLength(100).fontSize(14).layoutWeight(1)
            .onChange((s: string) => { this.query = s; this.hit = undefined; }).onSubmit(() => this.locate())
          if (this.hit) { this.action('下一处', () => this.locate()) }
          else { this.action('定位', () => this.locate()) }
        }.width('100%')
        if (this.hit) {
          Text(this.hit.label).fontColor($r('app.color.wb_accent')).fontSize(14)
          Text() {
            Span(this.hit.excerpt.slice(0, (this.hit.focus ?? 0) - this.hit.start))
            Span(this.query.trim()).fontWeight(FontWeight.Bold).fontColor($r('app.color.wb_accent'))
            Span(this.hit.excerpt.slice((this.hit.focus ?? 0) - this.hit.start + this.query.trim().length))
          }.fontColor($r('app.color.wb_text')).fontSize(14).lineHeight(21)
          Row({ space: 8 }) {
            this.action('引用此段', () => {
              if (this.hit && this.desk.setReferences(this.session, this.desk.references.concat([this.hit]))) this.exitPage();
              else this.note = '无法添加，请检查版本、重复片段和引用数量。';
            })
            this.action('结束查找', () => { this.hit = undefined; this.query = ''; })
          }
        } else {
          Row({ space: 8 }) {
            this.action('编辑副本', () => { this.edit = this.body; this.mode = 'edit'; })
            this.action('另存', () => { this.deliver('另存'); })
            this.action('分享', () => { this.mode = 'share'; })
          }
          if (this.version.original) {
            Row({ space: 8 }) {
              this.action('核对原件', () => { this.compare(); })
              this.action('解除关联', () => { this.mode = 'revoke'; })
            }
          }
          if (this.receipts.length) {
            IBestButton({ text: '交付记录 · ' + this.receipts.length, plain: true, btnBorderRadius: 8, buttonSize: 'small',
              color: $r('app.color.wb_action'), disabled: this.busy, onBtnClick: () => { this.mode = 'history'; } })
          }
        }
      }
    }
  }

  @Builder
  previewPane() {
    this.heading(this.name)
    this.provenance()
    if (!this.mode && !this.restoring && !this.hit) {
      Row({ space: 10 }) {
        if (this.deleting) {
          this.action('取消', () => { this.deleting = false; })
          this.action('确认移除副本', () => {
            try { this.checked(); this.desk.changeDocument(this.session, this.name); this.preview(''); }
            catch (err) { this.note = '移除失败'; }
          })
        } else {
          if (this.desk.filesEnabled && !this.desk.selected) {
            this.action('请求读取', () => this.draft('读取文件：' + this.name))
          }
          this.action('移除', () => { this.deleting = true; })
        }
      }
      if (this.desk.permission !== 'readOnly' && this.name === 'review.md' && !this.desk.destination && !this.desk.selected && this.desk.filesEnabled &&
        this.body.includes('| 测试 | 待复核 |')) {
        this.action('修改示例', () => this.draft('修改示例文件'))
      }
    }
    if (this.deleting) { this.hint('同时清除历史版本和交付记录。原件、另存文件和已发送的内容不受影响。') }
    if (!this.hit && !this.mode && this.previous && !this.deleting) {
      if (this.restoring) {
        this.hint('上一版预览 · 确认后撤销最近一次修改')
        Text(this.previous.slice(0, 2000)).fontSize(14).fontColor($r('app.color.wb_text'))
        Row({ space: 10 }) {
          this.action('取消回退', () => { this.restoring = false; })
          this.action('恢复上一版', () => {
            try { this.checked(); this.desk.undoDocument(this.name, this.previous); this.preview(this.name); this.note = '已恢复上一版'; }
            catch (err) { this.note = '回退失败，请重新打开文件'; }
          })
        }
      } else {
        this.action('查看上一版', () => { this.restoring = true; })
      }
    }
    if (this.mode === 'share' || this.mode === 'review') {
      this.hint('副本全文')
      Text(this.body).fontSize(14).lineHeight(21).fontColor($r('app.color.wb_text'))
    } else if (!this.mode && !this.hit) {
      this.hint(this.body.length > 4000 ? '预览前 4000 字，另存和分享包含全文。' : '副本全文')
      if (this.name.toLowerCase().endsWith('.md')) {
        HarnessMarkdown({ content: this.body.slice(0, 4000) })
      } else if (/\.(ets|ts|js|json5?|mjs|cjs)$/i.test(this.name)) {
        HarnessCodeBlock({ source: this.body.slice(0, 4000) })
      } else {
        Text(this.body.slice(0, 4000)).fontSize(15).lineHeight(22).fontColor($r('app.color.wb_text')).copyOption(CopyOptions.InApp)
      }
    }
  }

  build() {
    if (this.summaries) {
      SummaryPanel({ desk: this.desk, close: () => { this.summaries = false; } })
    } else if (this.library) {
      MemoryPanel({ desk: this.desk, close: () => { this.library = false; }, chat: () => this.exitPage() })
    } else if (this.project) {
      ProjectPanel({ desk: this.desk, close: () => { this.project = false; },
        preview: (name: string) => { this.project = false; this.preview(name); }, chat: () => this.exitPage() })
    } else {
      Column({ space: 10 }) {
        Row({ space: 12 }) {
          HarnessIconButton({ icon: 'arrow-left', label: '返回', action: () => {
            if (!this.busy) {
              if (this.name) this.preview('');
              else this.exitPage();
            }
          } })
          Text('文件与记忆').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.wb_text')).layoutWeight(1)
          if (!this.name && this.section === 1) { this.action('记忆库', () => { this.library = true; }) }
          if (!this.name && !this.section) { this.action('工作区', () => { this.project = true; }) }
        }.width('100%').border({ width: { bottom: 0.5 }, color: $r('app.color.wb_border') })
        if (!this.name) {
          ViewTabs({ labels: ['文件', '记忆', '上下文', '子任务'], active: this.section, selectTab: (i: number) => {
            if (!this.busy) { this.section = i; this.note = ''; this.content.scrollEdge(Edge.Top); }
          } })
        }
        if (this.note) { Text(this.note).fontSize(13).lineHeight(20).fontColor($r('app.color.wb_muted')) }
        Scroll(this.content) {
          Column({ space: 14 }) {
            if (this.name) { this.previewPane() }
            else { this.files() }
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 32 })
        }.layoutWeight(1).align(Alignment.Top)
      }.width('100%').height('100%').constraintSize({ maxWidth: 680 }).padding(18)
    }
  }
}
