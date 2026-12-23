import { ActiveBudgetClock } from '../../ohos/lifecycle/budget.mjs';

export function createCleanupBudget() {
  let clock;
  let closed = false;
  return Object.freeze({
    deadline(ms, reason) {
      if (closed) throw new Error('Guest cleanup budget owner is closed');
      if (!clock) {
        clock = new ActiveBudgetClock('ios-guest-cleanup');
      }
      return clock.deadline(undefined, ms, reason);
    },
    dispose() { closed = true; clock?.dispose(); },
  });
}
