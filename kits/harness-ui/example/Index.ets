import { ChatState, HarnessComposer, HarnessTranscript } from '@codelably/harness-ui';

// 仅演示独立组件接入，页面可将 submit、cancel 和 models 改接宿主回调。
@Entry
@ComponentV2
struct Index {
  @Local private chat: ChatState = new ChatState();
  private sequence: number = 0;

  aboutToAppear(): void {
    this.chat.reset('demo', [{ id: 'intro', kind: 'answer', text: '**你好！** 这是本地组件示例。' }]);
  }

  private submit(): void {
    const input = this.chat.draft.trim();
    if (!input) return;
    this.chat.draft = '';
    this.chat.append({ id: 'user-' + (++this.sequence), kind: 'user', text: input });
    this.chat.append({ id: 'answer-' + this.sequence, kind: 'answer', text: '收到。此示例不发送网络请求。' });
  }

  build() {
    Column({ space: 16 }) {
      HarnessTranscript({ state: this.chat }).layoutWeight(1)
      HarnessComposer({
        state: this.chat, submit: () => this.submit(),
        models: () => {
          this.chat.append({ id: 'hint-' + (++this.sequence), kind: 'status', text: '当前使用本地演示。' });
        }
      })
    }.width('100%').height('100%').padding(20)
  }
}
