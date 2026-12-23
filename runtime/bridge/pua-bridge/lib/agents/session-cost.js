export class SessionCost {
  #ended = new Set();
  #report = null;

  accept(events) {
    for (const event of events) {
      if (event.type !== 'turn.end' || this.#ended.has(event.turn)) continue;
      this.#ended.add(event.turn);
      if (event.cost !== undefined) this.#report = { ...event.cost };
    }
  }

  snapshot() {
    return this.#report === null ? null : { ...this.#report };
  }
}
