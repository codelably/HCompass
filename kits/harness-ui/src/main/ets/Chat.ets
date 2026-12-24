import { HarnessCodeBlock } from './CodeBlock';
import { KeyCode } from '@kit.InputKit';
import { IBestButton, IBestIcon, IBestTag } from '@ibestservices/ibest-ui-v2';

/** 仅包含可公开展示的会话投影，绝不传入工具或模型凭据。 */
export interface ChatLine {
  id: string;
  kind: string;
  text: string;
  steps?: string[];
  reusable?: boolean;
}

export interface SessionSummary {
  id: string;
  title: string;
  pinned?: boolean;
  folder?: string;
}

export class LineSource implements IDataSource {
  private listeners: DataChangeListener[] = [];
  private items: ChatLine[] = [];
  totalCount(): number { return this.items.length; }
  getData(index: number): ChatLine { return this.items[index]; }
  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) this.listeners.push(listener);
  }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((item: DataChangeListener) => item !== listener);
  }
  replace(lines: ChatLine[]): void {
    this.items = lines.slice();
    this.listeners.forEach((item: DataChangeListener) => item.onDataReloaded());
  }
  append(line: ChatLine): void {
    const index = this.items.push(line) - 1;
    this.listeners.forEach((item: DataChangeListener) => item.onDataAdd(index));
  }
}

@ObservedV2
export class ChatState {
  readonly feed: LineSource = new LineSource();
  @Trace draft: string = '';
  @Trace caret: number = -1;
  @Trace live: string = '';
  @Trace running: boolean = false;
  @Trace revision: number = 0;
  @Trace session: string = '';
  @Trace notice: string = '';
  @Trace model: string = '未配置模型';
  @Trace awaiting: string = '';
  @Trace proposed: string[] = [];
  @Trace origin: string = '';
  @Trace tasks: string[] = [];

  reset(id: string, lines: ChatLine[]): void {
    this.caret = -1;
    this.session = id;
    this.feed.replace(lines);
    this.live = '';
    this.notice = '';
    this.awaiting = '';
    this.tasks = [];
    this.draft = '';
    this.revision++;
  }

  append(line: ChatLine): void {
    this.feed.append(line);
    this.revision++;
  }
}

@ComponentV2
export struct HarnessMark {
  @Param markSize: number = 32;
  build() {
    Image($r('app.media.harness_mark')).width(this.markSize).height(this.markSize).accessibilityLevel('no')
  }
}

@ComponentV2
export struct HarnessIconButton {
  @Param icon: string = 'plus';
  @Param label: string = '';
  @Param tint: ResourceColor = $r('app.color.hh_text');
  @Event action: () => void = () => {};
  build() {
    Row() {
      IBestIcon({ name: this.icon, iconSize: 19, color: this.tint })
        .hitTestBehavior(HitTestMode.None)
    }
    .width(44).height(44).justifyContent(FlexAlign.Center).borderRadius(8)
    .hoverEffect(HoverEffect.Auto)
    .accessibilityGroup(true).accessibilityText(this.label).focusable(true)
    .onClick(() => this.action())
  }
}

@ComponentV2
export struct HarnessComposer {
  @Param suggestions: string[] = [];
  @Event pick: (command: string) => void = () => {};
  @Local private active: number = 0;
  @Local private dismissed: string = '';
  @Param showTools: boolean = false;
  @Event tools: () => void = () => {};
  @Param showReferences: boolean = false;
  @Event references: () => void = () => {};
  @Require @Param state: ChatState;
  @Event submit: () => void = () => {};
  @Event cancel: () => void = () => {};
  @Event models: () => void = () => {};

  private menuOpen(): boolean {
    return !this.state.running && this.suggestions.length > 0 && this.dismissed !== this.state.draft;
  }

  @Monitor('state.draft', 'state.session', 'state.caret')
  resetMenu(): void { this.active = 0; this.dismissed = ''; }

  private accept(): void {
    if (this.menuOpen()) {
      this.dismissed = this.state.draft;
      this.pick(this.suggestions[this.active] ?? this.suggestions[0]);
    } else if (!this.state.running && this.state.draft.trim()) {
      this.submit();
    }
  }

  build() {
    Column({ space: 6 }) {
      if (this.menuOpen()) {
        Column() {
          ForEach(this.suggestions, (item: string, i: number) => {
            Text(item).fontSize(14).fontColor($r('app.color.hh_text')).height(38).width('100%')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: 12, right: 10 })
              .backgroundColor(this.active === i ? $r('app.color.hh_tint') : Color.Transparent)
              .borderRadius(8).accessibilitySelected(this.active === i)
              .onClick(() => { this.active = i; this.accept(); })
          }, (item: string) => item)
        }.width('100%')
        Divider().strokeWidth(0.5).color($r('app.color.hh_border'))
      }
      TextArea({ text: this.state.draft, placeholder: this.showTools ? '发消息，输入 / 选择操作或 @ 引用' : '发消息或创建任务…' })
        .backgroundColor(Color.Transparent).padding({ left: 5, right: 5, top: 5, bottom: 3 })
        .fontSize(16).fontColor($r('app.color.hh_text')).placeholderColor($r('app.color.hh_muted'))
        .width('100%').maxLines(5).maxLength(32000).constraintSize({ minHeight: 46 })
        .onChange((value: string) => { this.state.draft = value; this.state.caret = -1; })
        .onTextSelectionChange((start: number, end: number) => { this.state.caret = start === end ? end : -2; })
        .onKeyEvent((event: KeyEvent) => {
          if (event.type !== KeyType.Down) return;
          const key = event.keyCode;
          if (this.menuOpen() && key === KeyCode.KEYCODE_ESCAPE) {
            this.dismissed = this.state.draft;
          } else if (this.menuOpen() && (key === KeyCode.KEYCODE_DPAD_UP || key === KeyCode.KEYCODE_DPAD_DOWN)) {
            const count = this.suggestions.length;
            this.active = (this.active + count + (key === KeyCode.KEYCODE_DPAD_UP ? -1 : 1)) % count;
          } else if (key === KeyCode.KEYCODE_ENTER && (this.menuOpen() || event.getModifierKeyState?.(['Ctrl']))) {
            this.accept();
          } else return;
          event.stopPropagation();
        })
      Row({ space: 4 }) {
        if (this.showTools && !this.state.running) {
          HarnessIconButton({ icon: 'plus', label: '添加文件与工具', action: () => this.tools() })
        }
        if (this.showReferences && !this.state.running) {
          Text('@').fontSize(19).fontColor($r('app.color.hh_muted')).width(44).height(44).textAlign(TextAlign.Center)
            .accessibilityText('引用资料').focusable(true).onClick(() => this.references())
        }
        Row({ space: 6 }) {
          Text(this.state.model).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.hh_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          if (!this.state.running) {
            IBestIcon({ name: 'arrow-down', iconSize: 12, color: $r('app.color.hh_muted') })
          }
        }.height(44).layoutWeight(1).justifyContent(FlexAlign.End).padding({ right: 10 })
        .onClick(() => this.models()).enabled(!this.state.running)
        .accessibilityGroup(true).accessibilityText('选择模型 ' + this.state.model)
        IBestButton({
          icon: this.state.running ? 'stop-circle-o' : 'arrow-up',
          color: $r('app.color.hh_action'), fontColor: Color.White, btnWidth: 38, btnHeight: 38,
          btnPadding: 0, btnFontSize: 22, round: true, disabled: !this.state.running && !this.state.draft.trim(),
          onBtnClick: () => {
            if (this.state.running) this.cancel();
            else this.accept();
          }
        }).accessibilityText(this.state.running ? '停止生成' : this.menuOpen() ? '选择操作' : '发送')
      }.width('100%')
    }.width('100%').padding({ left: 10, right: 10, top: 10, bottom: 6 }).borderRadius(22).border({ width: 1, color: $r('app.color.hh_border') })
    .backgroundColor($r('app.color.hh_bg')).shadow({ radius: 14, color: '#10000000', offsetY: 2 })
  }
}

interface MarkdownBlock {
  text: string;
  code: boolean;
  rows: string[][];
}

function cells(line: string): string[] {
  return line.trim().slice(1, -1).split('|').map((cell: string) => cell.trim());
}

/** 仅识别带首尾竖线的小表格。复杂表格保留原文，代码块不作二次解析。 */
export function markdownBlocks(content: string): MarkdownBlock[] {
  const blocks: MarkdownBlock[] = [];
  const parts = content.split('```');
  if (parts.length > 128) return [{ text: content, code: false, rows: [] }];
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i];
    if (!part.trim()) continue;
    if (i % 2) {
      blocks.push({ text: part, code: true, rows: [] });
      continue;
    }
    const lines = part.split(/\r?\n/);
    let start = 0;
    for (let j = 0; j + 1 < lines.length && blocks.length < 64; j++) {
      if (!/^\s*\|.*\|\s*$/.test(lines[j]) || !/^\s*\|.*\|\s*$/.test(lines[j + 1])) continue;
      const head = cells(lines[j]);
      const divider = cells(lines[j + 1]);
      if (head.length < 2 || head.length > 6 || divider.length !== head.length ||
        !divider.every((s: string) => /^:?-{3,}:?$/.test(s))) continue;
      const rows: string[][] = [head];
      let end = j + 2;
      while (rows.length <= 31 && end < lines.length && /^\s*\|.*\|\s*$/.test(lines[end])) rows.push(cells(lines[end++]));
      if (rows.length > 31 || rows.some((row: string[]) => row.length !== head.length)) continue;
      const before = lines.slice(start, j).join('\n');
      if (before.trim()) blocks.push({ text: before, code: false, rows: [] });
      blocks.push({ text: '', code: false, rows });
      start = end;
      j = end - 1;
    }
    const rest = lines.slice(start).join('\n');
    if (rest.trim()) blocks.push({ text: rest, code: false, rows: [] });
  }
  return blocks;
}

interface Fragment {
  value: string;
  bold: boolean;
  mono: boolean;
}

function inline(text: string): Fragment[] {
  const result: Fragment[] = [];
  const chunks = text.split(/(\*\*[^*\n]+\*\*|`[^`\n]+`)/g);
  for (const chunk of chunks) {
    const bold = chunk.startsWith('**') && chunk.endsWith('**') && chunk.length > 4;
    const mono = chunk.startsWith('`') && chunk.endsWith('`') && chunk.length > 2;
    result.push({ value: bold ? chunk.slice(2, -2) : mono ? chunk.slice(1, -1) : chunk, bold, mono });
  }
  return result;
}

@ComponentV2
export struct HarnessMarkdown {
  @Param content: string = '';
  build() {
    Column({ space: 8 }) {
      ForEach(markdownBlocks(this.content), (block: MarkdownBlock) => {
        if (block.rows.length) {
          Scroll() {
            Column() {
              ForEach(block.rows, (row: string[], index: number) => {
                Row() {
                  ForEach(row, (cell: string) => {
                    Text(cell).width(142).padding(9).fontSize(14).lineHeight(21).fontColor($r('app.color.hh_text'))
                      .fontWeight(index === 0 ? FontWeight.Medium : FontWeight.Normal).copyOption(CopyOptions.InApp)
                  })
                }.backgroundColor(index % 2 === 0 ? $r('app.color.hh_soft') : Color.Transparent)
              })
            }.borderRadius(10).clip(true)
          }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
        } else if (block.code) {
          Text(block.text.split('\n')[0].match(/^[\w+-]{1,24}$/)?.[0] ?? '代码')
            .fontColor($r('app.color.hh_accent')).fontSize(12).fontWeight(FontWeight.Medium)
          HarnessCodeBlock({ source: block.text.replace(/^[\w+-]*\n/, '').trimEnd() })
        } else if (block.text.trim()) {
          Text() {
            ForEach(inline(block.text.trim().replace(/^#{1,4}\s+(.+)$/gm, '**$1**').replace(/^[-*] /gm, '• ')),
              (piece: Fragment) => {
                Span(piece.value).fontWeight(piece.bold ? FontWeight.Medium : FontWeight.Normal)
                  .fontFamily(piece.mono ? 'monospace' : 'HarmonyOS Sans')
              })
          }.fontSize(15).lineHeight(25).fontColor($r('app.color.hh_text')).width('100%')
          .copyOption(CopyOptions.InApp)
        }
      })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct ToolCard {
  @Param title: string = '';
  @Param done: boolean = false;
  build() {
    Row({ space: 9 }) {
      IBestIcon({ name: this.done ? 'passed' : 'todo-list-o', color: $r('app.color.hh_accent'), iconSize: 18 })
      Text(this.title).fontSize(14).fontColor($r('app.color.hh_text')).layoutWeight(1)
    }.padding(13).backgroundColor($r('app.color.hh_soft')).width('100%').borderRadius(8)
  }
}

@ComponentV2
export struct ArtifactView {
  @Param items: string[] = [];
  build() {
    Column({ space: 13 }) {
      Row({ space: 9 }) {
        IBestIcon({ name: 'completed-o', iconSize: 19, color: $r('app.color.hh_accent') })
        Text('已保存的待办').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.hh_text'))
        Blank()
        IBestTag({ text: this.items.length.toString(), color: $r('app.color.hh_action'), textColor: Color.White, round: true })
      }.width('100%')
      ForEach(this.items, (item: string, i: number) => {
        Row({ space: 10 }) {
          Text((i + 1).toString()).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.hh_accent'))
          Text(item).fontSize(15).lineHeight(22).fontColor($r('app.color.hh_text')).layoutWeight(1)
            .copyOption(CopyOptions.InApp)
        }.width('100%')
      })
    }.padding(16).width('100%').borderRadius(10).backgroundColor($r('app.color.hh_soft'))
  }
}
