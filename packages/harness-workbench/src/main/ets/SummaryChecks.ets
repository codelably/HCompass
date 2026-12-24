import { relationalStore } from '@kit.ArkData';
import { SummaryPin, createSummaryPin, SummaryInspection, SummaryPart } from '@codelably/harness';
import { util } from '@kit.ArkTS';

export class SummaryPins {
  private db: relationalStore.RdbStore;
  private key: string;

  constructor(db: relationalStore.RdbStore, scope: string) {
    this.db = db;
    this.key = scope;
  }

  list(): SummaryPin[] {
    const rows = this.db.querySqlSync('SELECT payload FROM hh_summary_pins WHERE scope=? ORDER BY rowid', [this.key]);
    const pins: SummaryPin[] = [];
    try {
      while (rows.goToNextRow()) pins.push(JSON.parse(rows.getString(0)) as SummaryPin);
      return pins;
    } finally { rows.close(); }
  }

  add(view: SummaryInspection, part: SummaryPart, phrase: string, conflict: string): void {
    const pins = this.list();
    if (pins.length >= 12) throw new Error('Pin limit');
    const pin = createSummaryPin(util.generateRandomUUID(), view, part, phrase, conflict, pins);
    this.db.executeSync('INSERT INTO hh_summary_pins VALUES(?,?,?)', [this.key, pin.id, JSON.stringify(pin)]);
  }

  remove(id: string): void {
    this.db.executeSync('DELETE FROM hh_summary_pins WHERE scope=? AND id=?', [this.key, id]);
  }
}
