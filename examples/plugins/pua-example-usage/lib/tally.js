export const emptyTotals = () => ({ input: 0, cached: 0, cacheWrite: 0, output: 0, reasoning: 0, calls: 0 })

const count = (v) => (typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : 0)

export function usageOf(event) {
  if (event?.type !== 'assistant/message') return undefined
  const u = event.data?.usage
  if (typeof u !== 'object' || u === null) return undefined
  const totals = {
    input: count(u.inputTokens),
    cached: count(u.cacheReadTokens),
    cacheWrite: count(u.cacheWriteTokens),
    output: count(u.outputTokens),
    reasoning: count(u.reasoningTokens),
    calls: 1,
  }
  const model = event.data?.message?.source?.model
  return { totals, model: typeof model === 'string' && model !== '' ? model : '' }
}

export function addTotals(a, b) {
  for (const k of Object.keys(a)) a[k] += b[k] ?? 0
  return a
}

export const totalTokens = (t) => t.input + t.cached + t.cacheWrite + t.output

export function cacheHitRate(t) {
  const prompt = t.input + t.cached + t.cacheWrite
  return prompt === 0 ? null : t.cached / prompt
}

export function sessionTotals(events, inherited = 0) {
  const totals = emptyTotals()
  for (let i = inherited; i < events.length; i++) {
    const u = usageOf(events[i])
    if (u !== undefined) addTotals(totals, u.totals)
  }
  return totals
}

export function lastSeq(events) {
  let last = -1
  for (const event of events) if (Number.isInteger(event?.seq) && event.seq > last) last = event.seq
  return last
}

export function compact(n) {
  if (!Number.isFinite(n) || n < 0) return '—'
  if (n < 1000) return String(Math.round(n))
  if (n < 1e5) return `${(n / 1e3).toFixed(1).replace(/\.0$/, '')}k`
  if (n < 1e6) return `${Math.round(n / 1e3)}k`
  return `${(n / 1e6).toFixed(2).replace(/\.?0+$/, '')}M`
}

export const percent = (r) => (r === null || !Number.isFinite(r) ? '—' : `${Math.round(r * 100)}%`)

export function dayKey(ms) {
  const d = new Date(ms)
  const p = (n) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`
}

export function lastDays(today, n) {
  const [y, m, d] = today.split('-').map(Number)
  const out = []
  for (let i = n - 1; i >= 0; i--) out.push(dayKey(new Date(y, m - 1, d - i, 12).getTime()))
  return out
}
