interface Segment {
  value: string;
  tone: string;
}

// 只分词，不求值。大段文本回退到单个 Span，避免流式更新时不断创建大量节点。
export function codeSegments(source: string): Segment[] {
  const plain: Segment = { value: source, tone: 'text' };
  if (source.length > 8000) return [plain];
  const pattern = /\/\/[^\n]*|"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|\b(?:export|import|from|as|const|let|var|function|return|if|else|class|struct|interface|type|new|private|public|async|await|extends|implements|throw|for|of|in|true|false|null|undefined|\d+(?:\.\d+)?)\b/g;
  const parts: Segment[] = [];
  let cursor = 0;
  let item = pattern.exec(source);
  while (item) {
    if (parts.length >= 300) return [plain];
    if (item.index > cursor) parts.push({ value: source.slice(cursor, item.index), tone: 'text' });
    const value = item[0];
    const tone = value.startsWith('//') ? 'muted' : /^["']/.test(value) ? 'string' : 'keyword';
    parts.push({ value, tone });
    cursor = item.index + value.length;
    item = pattern.exec(source);
  }
  if (cursor < source.length) parts.push({ value: source.slice(cursor), tone: 'text' });
  return parts;
}

@ComponentV2
export struct HarnessCodeBlock {
  @Require @Param source: string;

  private color(tone: string): ResourceColor {
    if (tone === 'muted') return $r('app.color.hh_muted');
    if (tone === 'keyword') return $r('app.color.hh_accent');
    return $r('app.color.hh_text');
  }

  build() {
    Text() {
      ForEach(codeSegments(this.source), (part: Segment) => {
        Span(part.value).fontColor(this.color(part.tone))
          .fontWeight(part.tone === 'keyword' ? FontWeight.Medium : FontWeight.Normal)
      }, (part: Segment, index: number) => index + '/' + part.tone + '/' + part.value)
    }.fontSize(14).fontFamily('monospace').lineHeight(21).width('100%').padding(12)
      .backgroundColor($r('app.color.hh_soft')).borderRadius(8).copyOption(CopyOptions.InApp)
  }
}
