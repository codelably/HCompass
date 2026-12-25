import { common, abilityAccessCtrl } from '@kit.AbilityKit';
import { calendarManager } from '@kit.CalendarKit';
import { EventDraft, localTime } from './DesktopAgent';

async function calendarFor(context: common.UIAbilityContext, check: () => void): Promise<calendarManager.Calendar> {
  check();
  if (!canIUse('SystemCapability.Applications.CalendarData')) throw new Error('Calendar unavailable');
  const grant = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context,
    ['ohos.permission.READ_CALENDAR', 'ohos.permission.WRITE_CALENDAR']);
  check();
  if (grant.authResults.length !== 2 || grant.authResults.some((status: number) => status !== 0)) {
    throw new Error('Permission');
  }
  try {
    const calendar = await calendarManager.getCalendarManager(context).getCalendar();
    check();
    return calendar;
  } catch (error) {
    check();
    throw new Error('Calendar unavailable');
  }
}

function labelOf(draft: EventDraft): string {
  return '「' + draft.title + '」' + localTime(draft.start) + ' 至 ' + localTime(draft.end);
}

function receipt(item: calendarManager.Event, draft: EventDraft, action: string): string {
  const result = '已' + action + '并核对日程' + labelOf(draft) + '。';
  if (draft.remind === undefined) return result;
  const when = draft.remind === 0 ? '开始时提醒' : '提前 ' + draft.remind + ' 分钟提醒';
  return result + (item.reminderTime?.includes(draft.remind) ? '已设置' + when + '。' : '未能核实提醒，请在日历中检查。');
}

function matches(item: calendarManager.Event, id: number, draft: EventDraft): boolean {
  return item.id === id && item.title === draft.title && item.startTime === draft.start && item.endTime === draft.end;
}

export async function addAppointment(context: common.UIAbilityContext, draft: EventDraft,
  check: () => void, submitted: () => void): Promise<string> {
  let calendar: calendarManager.Calendar;
  try {
    calendar = await calendarFor(context, check);
  } catch (error) {
    check();
    if ((error as Error).message === 'Calendar unavailable') throw new Error('Calendar unavailable');
    return '未获得本应用的日历读写授权，未创建日程。';
  }
  check();
  if (draft.start <= Date.now()) return '开始时间已过，未创建日程。';
  const event: calendarManager.Event = { type: calendarManager.EventType.NORMAL,
    title: draft.title, startTime: draft.start, endTime: draft.end };
  if (draft.remind !== undefined) event.reminderTime = [draft.remind];
  submitted();
  try {
    const id = await calendar.addEvent(event);
    check();
    if (!Number.isSafeInteger(id) || id <= 0) throw new Error('No receipt');
    const entries = await calendar.getEvents(calendarManager.EventFilter.filterById([id]));
    check();
    const match = entries.find((item: calendarManager.Event) => matches(item, id, draft));
    if (!match) throw new Error('No match');
    return receipt(match, draft, '创建');
  } catch (error) {
    check();
    return '已请求创建日程' + labelOf(draft) + '，但未能核实写入结果。请先检查系统日历，避免重复创建。';
  }
}

function single(item: calendarManager.Event): boolean {
  return !!item.title?.trim() && item.title.length <= 120 && !/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]|data:image|base64,/i.test(item.title) &&
    item.type === calendarManager.EventType.NORMAL && !item.recurrenceRule && !item.attendee?.length &&
    !item.isAllDay && !!item.id && item.id > 0 && item.startTime < item.endTime;
}

/** A task-scoped selection. System IDs never travel through the model or conversation. */
export class AppointmentBook {
  private calendar?: calendarManager.Calendar;
  private selected: calendarManager.Event[] = [];

  async lookup(context: common.UIAbilityContext, start: number, end: number, check: () => void): Promise<EventDraft[]> {
    this.selected = [];
    const calendar = await calendarFor(context, check);
    check();
    this.calendar = calendar;
    // Calendar Kit on PC can omit events that end outside the requested interval.
    // Include the full duration of a single appointment, then match exact starts locally.
    const rows = await calendar.getEvents(calendarManager.EventFilter.filterByTime(start - 60000, end + 86400000));
    check();
    const found = rows.filter((e: calendarManager.Event) => e.startTime >= start && e.startTime < end && single(e));
    if (found.length > 12) throw new Error('Too many events');
    this.selected = found.sort((a: calendarManager.Event, b: calendarManager.Event) => a.startTime - b.startTime);
    return this.selected.map((e: calendarManager.Event): EventDraft => {
      return { title: e.title!, start: e.startTime, end: e.endTime, remind: e.reminderTime?.[0] };
    });
  }

  async change(index: number, replacement: EventDraft | undefined, check: () => void,
    submitted: () => void): Promise<string> {
    check();
    const calendar = this.calendar;
    const original = this.selected[index];
    this.selected = [];
    if (!calendar || !original || !original.id) throw new Error('Invalid appointment');
    const id = original.id;
    const before: EventDraft = { title: original.title!, start: original.startTime, end: original.endTime };
    const filter = calendarManager.EventFilter.filterById([id]);
    const rows = await calendar.getEvents(filter);
    check();
    const current = rows[0];
    if (rows.length !== 1 || !single(current) || !matches(current, id, before) ||
      JSON.stringify(current.reminderTime) !== JSON.stringify(original.reminderTime) ||
      current.identifier !== original.identifier || current.startTime <= Date.now()) {
      return '日程已变化、已开始或不存在，本次未修改。请重新核对。';
    }
    if (replacement) {
      if (replacement.start <= Date.now()) return '新开始时间已过，未改期。';
      current.title = replacement.title;
      current.startTime = replacement.start;
      current.endTime = replacement.end;
      if (replacement.remind !== undefined) current.reminderTime = [replacement.remind];
    }
    submitted();
    try {
      if (replacement) await calendar.updateEvent(current);
      else await calendar.deleteEvent(id);
      check();
      const after = await calendar.getEvents(filter);
      check();
      if (!replacement && !after.length) return '已取消并核对日程' + labelOf(before) + '。';
      if (replacement && after.length === 1 && matches(after[0], id, replacement)) {
        if (replacement.remind === undefined && JSON.stringify(after[0].reminderTime) !== JSON.stringify(original.reminderTime)) {
          return '已修改并核对日程' + labelOf(replacement) + '，但提醒设置与原记录不同，请在日历中核对。';
        }
        return receipt(after[0], replacement, '修改');
      }
    } catch (error) { check(); }
    return '已请求' + (replacement ? '修改' : '取消') + '日程' + labelOf(before) +
      '，但未能核实结果。请先检查系统日历，避免重复操作。';
  }
}
