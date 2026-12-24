export function withAgentActivity(source) {
  for (const [from, to] of [
    ['  let stalled;\n  let closed = false;', '  let stalled;\n  const inFlight = new Set();\n  let closed = false;'],
    ['if (!active || blocked || view.phase === "tool") return;', 'if (!active || blocked || inFlight.size) return;'],
    ['      const now2 = deps.now();\n      if (method === NOTIFY.turnStarted) {',
      `      const now2 = deps.now();
      const current = rec4(params.item);
      if (method === NOTIFY.turnCompleted || method === NOTIFY.threadStatusChanged && params.status?.type === "idle") inFlight.clear();
      if (method === NOTIFY.threadCompacted || method === NOTIFY.itemCompleted && current?.type === "contextCompaction") {
        inFlight.delete("compact");
        if (view.phase === "compaction") set2("thinking", codexText("codex-working-thinking"));
      }
      if (method === NOTIFY.itemStarted || method === NOTIFY.itemCompleted) {
        const key = current?.type === "contextCompaction" ? "compact" : current?.id;
        if (method === NOTIFY.itemCompleted) inFlight.delete(key);
        else if (current?.type === "contextCompaction" || TOOL_ITEM_TYPES.has(current?.type)) inFlight.add(key);
      }
      if (method === NOTIFY.turnStarted) {`],
    ['    reset() {\n      active = false;\n      blocked = false;', '    reset() {\n      inFlight.clear();\n      active = false;\n      blocked = false;'],
    ['          case "webSearch":\n            set2("tool",', `          case "contextCompaction":
            set2("compaction", "Compacting context");
            break;
          case "imageView":
          case "imageGeneration":
          case "dynamicToolCall":
          case "sleep":
            set2("tool", str3(item?.tool) ?? item.type);
            break;
          case "webSearch":
            set2("tool",`],
    ['["commandExecution", "fileChange", "mcpToolCall", "collabAgentToolCall", "webSearch"].includes(str3(item?.type) ?? "")',
      'TOOL_ITEM_TYPES.has(item?.type)'],
    ['ctx.compactionSeen = true;\n        out.push({ type: "compaction.start"', 'ctx.compactionSeen = ctx.compacting = true;\n        out.push({ type: "compaction.start"'],
    ['        out.push({ type: "compaction.end", ok: true, contextReplaced: true, time });',
      `        if (ctx.compactionSeen && !ctx.compacting) return out;
        ctx.compactionSeen = true;
        ctx.compacting = false;
        const error = str3(item.error?.message) ?? str3(item.error);
        const ok = !error && item.status !== "failed" && item.status !== "interrupted";
        out.push({ type: "compaction.end", ok, error, contextReplaced: ok, time });`],
    ['  ctx.openTools.clear();\n  closeStep(ctx, out);', `  ctx.openTools.clear();
  if (ctx.compacting) {
    ctx.compacting = false;
    out.push({ type: "compaction.end", ok: reason.kind === "completed", error: reason.message, time });
  }
  closeStep(ctx, out);`],
    ['if (!ctx.compactionSeen) out.push({ type: "compaction.end", ok: true, contextReplaced: true, time: now2 });',
      `if (ctx.compacting || !ctx.compactionSeen) {
          ctx.compactionSeen = true;
          ctx.compacting = false;
          out.push({ type: "compaction.end", ok: true, contextReplaced: true, time: now2 });
        }`],
    ['type: "tool.progress", callId, elapsedMs: Math.max(0, now2 - open.startedAt)', 'type: "tool.progress", callId, message: str3(params.message), elapsedMs: Math.max(0, now2 - open.startedAt)'],
    ['key: `hook:${id}`,', 'key: `hook:${id}`, hook: { event, status, duration },'],
    ['      const started = [...translator.userPrompt(input.clientMessageId, input.text, blocks, input.images), { type: "session.status", status: "running" }];',
      `      const started = [...translator.userPrompt(input.clientMessageId, input.text, blocks, input.images), { type: "session.status", status: "running" }];
      const command = input.text.trim().match(/^\\/(compact|compress)(?:\\s|$)/u)?.[1];
      if (command && commands.some(c => c.name.replace(/^\\//, "") === command)) {
        translator.compacting = true;
        started.push({ type: "compaction.start", trigger: "manual", time: now() });
      }`],
    ['    this.turnOpen = false;\n    this.afterTool = false;\n    if (usage !== void 0) events.push({ type: "usage"', `    this.turnOpen = false;
    this.afterTool = false;
    if (this.compacting) {
      this.compacting = false;
      events.push({ type: "compaction.end", ok: reason.kind === "completed", error: reason.message, time: now() });
    }
    if (usage !== void 0) events.push({ type: "usage"`],
  ]) {
    if (source.split(from).length !== 2) throw Error('Review agent activity integration at ' + from);
    source = source.replace(from, () => to);
  }
  return source;
}
