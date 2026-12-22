export function toolName(e) {
  // Some ACP adapters supply only the generic category in name and put
  // the tool identifier before the arguments in the presentation title.
  if (e.name && e.name !== 'other') return e.name;
  return e.presentation?.title?.match(/^[\w.-]+(?=[\s(:]|$)/)?.[0] || 'Tool';
}

// Replay and live events use the same counters. Some backends send only
// turn totals, others also send one usage event per model step.
export class Metrics {
  turns = 0;
  steps = 0;
  paths = new Set();
  elapsed = 0;
  tokens = 0;
  cached = 0;
  output = 0;
  partial = false;
  tools = new Map();

  add(usage) {
    // Host usage.input excludes both cache reads and writes.
    this.tokens +=
      usage.total ?? (usage.input || 0) + (usage.output || 0) + (usage.cacheRead || 0) + (usage.cacheWrite || 0);
    this.cached += usage.cacheRead || 0;
    this.output += usage.output || 0;
    this.hasUsage = true;
  }

  apply(e) {
    switch (e.type) {
      case 'session.ready':
        this.version = e.backendVersion;
        this.mode = e.permissionMode;
        this.effort = e.effort;
        break;
      case 'mode.changed':
        this.mode = e.modeId ?? e.mode;
        break;
      case 'effort.changed':
        this.effort = e.effort;
        break;
      case 'turn.start':
        this.turns++;
        this.start = e.time;
        this.previousOutput = this.output;
        this.hasUsage = false;
        this.messageUsage = [];
        break;
      case 'step.start':
        this.steps++;
        break;
      case 'tool.call':
        this.tools.set(e.callId, toolName(e));
        break;
      case 'tool.result':
        this.tools.delete(e.callId);
        if (!e.isError) {
          for (const diff of e.presentation?.diffs || e.structured?.diffs || [])
            if (diff.path) this.paths.add(diff.path);
        }
        break;
      case 'assistant.message':
        if (e.usage) (this.messageUsage ??= []).push(e.usage);
        break;
      case 'usage':
        if (e.usage) this.add(e.usage);
        break;
      case 'turn.end': {
        this.lastDuration = Number.isFinite(this.start) && Number.isFinite(e.time)
          ? Math.max(0, e.time - this.start) : undefined;
        const duration = this.lastDuration ?? 0;
        this.elapsed += duration;
        if (!this.hasUsage) {
          if (e.usage) this.add(e.usage);
          else for (const usage of this.messageUsage || []) this.add(usage);
        }
        // Codex may replay a whole thread but report only its last step's
        // usage after the final turn.end. Never extrapolate it over history.
        if (!this.hasUsage) this.partial = true;
        const output = this.output - this.previousOutput;
        this.rate = duration && output > 0 ? (output * 1000) / duration : undefined;
        this.start = undefined;
        this.tools.clear();
        break;
      }
    }
  }

  summary() {
    const { turns, steps, elapsed, tokens, cached, output, version, mode, start } = this;
    return {
      turns,
      steps,
      elapsed,
      tokens,
      partial: this.partial,
      rate: this.rate,
      cached,
      output,
      version,
      mode,
      start,
      files: this.paths.size,
      tool: this.tools.values().next().value,
    };
  }
}
