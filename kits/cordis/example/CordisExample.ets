import { Cordis, CordisPlugin, PluginContext, ServiceKey, EventKey } from '@codelably/cordis';

// 服务与消息契约放在共享模块里。两端都要导入同一个键实例。
interface Greeter {
  greet(name: string): string;
}

class Notice {
  readonly text: string;
  constructor(text: string) { this.text = text; }
}

const GREETER = new ServiceKey<Greeter>('demo.greeter');
const NOTICE = new EventKey<Notice>('demo.notice');

class GreetingPlugin implements CordisPlugin, Greeter {
  readonly id: string = 'greeting';
  private prefix: string;

  constructor(prefix: string) { this.prefix = prefix; }

  apply(ctx: PluginContext): void {
    ctx.provide(GREETER, this);
  }

  greet(name: string): string { return this.prefix + name; }
}

class InboxPlugin implements CordisPlugin {
  readonly id: string = 'inbox';
  readonly requires: string[] = ['greeting'];
  private context?: PluginContext;
  readonly history: string[] = [];

  apply(ctx: PluginContext): void {
    // 每次重挂都重新注入，旧订阅会随旧作用域自动释放。
    const greeter = ctx.inject(GREETER);
    this.context = ctx;
    ctx.defer(() => { this.context = undefined; });
    ctx.on(NOTICE, (message: Notice) => {
      this.history.push(greeter.greet(message.text));
    });
  }

  send(name: string): void {
    const ctx = this.context;
    if (!ctx || !ctx.isActive()) throw new Error('Inbox inactive');
    const errors = ctx.emit(NOTICE, new Notice(name));
    if (errors.length > 0) throw errors[0];
  }
}

// 在页面或测试中调用，预期返回“你好，小明 / 欢迎，小明”。
export async function runCordisExample(): Promise<string> {
  const host = new Cordis();
  const inbox = new InboxPlugin();
  try {
    // 声明依赖后，数组顺序不影响 greeting 先启动。
    await host.mount([inbox, new GreetingPlugin('你好，')]);
    inbox.send('小明');
    // 同 ID 替换已有代码，inbox 也会重新挂载。
    await host.reload(new GreetingPlugin('欢迎，'));
    inbox.send('小明');
    const issues = await host.unmount('greeting', true);
    if (issues.length > 0) throw issues[0].error;
    return inbox.history.join(' / ');
  } finally {
    await host.close();
  }
}
