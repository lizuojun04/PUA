import notificationManager from '@ohos.notificationManager';
import reminderAgentManager from '@ohos.reminderAgentManager';

const FIRST_ID = 1400000000;

export class TimerReminders {
  private static reminders: Map<string, number> = new Map<string, number>();

  static async schedule(id: string, atMs: number, title: string, text: string,
    bundleName: string, abilityName: string): Promise<void> {
    await TimerReminders.cancel(id);
    const used = new Set<number>();
    const valid = await reminderAgentManager.getAllValidReminders();
    valid.forEach((item: reminderAgentManager.ReminderInfo): void => {
      const n = item.reminderReq.notificationId;
      if (n !== undefined) used.add(n);
    });
    let notificationId = FIRST_ID;
    while (used.has(notificationId)) notificationId++;
    const request: reminderAgentManager.ReminderRequestTimer = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
      triggerTimeInSeconds: Math.max(1, Math.round((atMs - Date.now()) / 1000)),
      title: title, content: text, notificationId: notificationId,
      slotType: notificationManager.SlotType.SERVICE_INFORMATION
    };
    if (bundleName !== '' && abilityName !== '') request.wantAgent = { pkgName: bundleName, abilityName: abilityName };
    TimerReminders.reminders.set(id, await reminderAgentManager.publishReminder(request));
  }

  static async cancel(id: string): Promise<void> {
    const reminder = TimerReminders.reminders.get(id);
    if (reminder === undefined) return;
    TimerReminders.reminders.delete(id);
    try {
      await reminderAgentManager.cancelReminder(reminder);
    } catch (error) {
    }
  }
}
