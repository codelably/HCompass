import { AgentExtensionAbility, common, Want } from '@kit.AbilityKit';
import { AgentAccess } from './AgentAccess';
import { NotesChannel, NOTES_SKILL } from './NotesChannel';

class Connection {
  channel?: NotesChannel;
  access?: AgentAccess;
  authenticating: boolean = false;
  timer: number = -1;
}

export default class HarnessAgent extends AgentExtensionAbility {
  private peers: Map<common.AgentHostProxy, Connection> = new Map();
  private enabled: boolean = false;

  onCreate(want: Want): void {
    const card = this.context.agentCard;
    if (!card || !Array.isArray(card.skills)) return;
    this.enabled = card.agentId === 'hcompass_notes' && card.skills.length === 1 && card.skills[0].id === NOTES_SKILL;
  }

  onConnect(want: Want, proxy: common.AgentHostProxy): void {
    if (!this.enabled || this.peers.has(proxy) || this.peers.size >= 8) return;
    const peer = new Connection();
    this.peers.set(proxy, peer);
    peer.timer = setTimeout(() => this.drop(proxy), 60000);
  }

  onAuth(proxy: common.AgentHostProxy, handshakeData: string): void {
    const peer = this.peers.get(proxy);
    if (!peer || peer.channel || peer.authenticating) return;
    peer.authenticating = true;
    this.authorize(proxy, peer, handshakeData);
  }

  private async authorize(proxy: common.AgentHostProxy, peer: Connection, code: string): Promise<void> {
    try {
      const access = await AgentAccess.open(this.context);
      if (this.peers.get(proxy) !== peer) { await access.close(); return; }
      peer.access = access;
      const lease = access.claim(code);
      if (!lease) {
        proxy.authorize('{"ok":false}');
        this.drop(proxy);
        return;
      }
      peer.channel = new NotesChannel(() => access.valid(lease));
      clearTimeout(peer.timer);
      peer.timer = setTimeout(() => this.drop(proxy), 180000);
      proxy.authorize('{"ok":true}');
    } catch (err) { this.drop(proxy); }
  }

  onData(proxy: common.AgentHostProxy, data: string): void {
    try {
      const channel = this.peers.get(proxy)?.channel;
      proxy.sendData(channel ? channel.receive(data) :
        '{"jsonrpc":"2.0","id":null,"error":{"code":-32001,"message":"Authorization required"}}');
    } catch (err) { this.drop(proxy); }
  }

  private drop(proxy: common.AgentHostProxy): void {
    const peer = this.peers.get(proxy);
    if (!peer) return;
    clearTimeout(peer.timer);
    peer.channel?.close();
    peer.access?.close();
    this.peers.delete(proxy);
  }

  onDisconnect(want: Want, proxy: common.AgentHostProxy): void { this.drop(proxy); }

  onDestroy(): void {
    this.enabled = false;
    this.peers.forEach((peer: Connection, proxy: common.AgentHostProxy) => this.drop(proxy));
  }
}
