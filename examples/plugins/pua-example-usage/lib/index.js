import { Ledger } from './ledger.js'
import { addTotals, lastSeq, sessionTotals, usageOf } from './tally.js'
import { stripData, summaryText, usageData, usageView, words } from './view.js'

export const name = 'pua-example-usage'

export function apply(ctx, options = {}) {
  const ledger = new Ledger(options.ledgerPath === undefined ? {} : { path: options.ledgerPath })
  const chats = new Map()
  const listeners = new Set()

  const sessions = () => {
    try {
      return ctx.get('sessions')
    } catch {
      return undefined
    }
  }

  function look(session) {
    let events
    try {
      events = session.snapshotEvents()
    } catch {
      return undefined
    }
    const inherited = session.inheritedEventCount ?? 0
    const entry = { totals: sessionTotals(events, inherited), seq: lastSeq(events) }
    ledger.backfill(session.id, events, inherited)
    chats.set(session.id, entry)
    return entry
  }

  function chat(sessionId) {
    if (typeof sessionId !== 'string') return null
    const known = chats.get(sessionId)
    if (known !== undefined) return known.totals
    const session = sessions()?.get?.(sessionId)
    if (session === undefined) return null
    return look(session)?.totals ?? null
  }

  ctx.on('session/event', (session, event) => {
    const usage = usageOf(event)
    if (usage === undefined) return
    const seq = Number.isInteger(event.seq) ? event.seq : undefined
    const known = chats.get(session.id) ?? (typeof session.snapshotEvents === 'function' ? look(session) : undefined)
    ledger.add(typeof event.time === 'number' ? event.time : Date.now(), usage.totals, usage.model, session.id, seq)
    if (known !== undefined && (seq === undefined || seq > known.seq)) {
      addTotals(known.totals, usage.totals)
      if (seq !== undefined) known.seq = seq
    }
    for (const notify of listeners) notify()
  })
  ctx.on('session/disposed', (session) => chats.delete(session.id))
  ctx.effect(() => () => ledger.dispose())

  const watch = (push) => {
    push()
    listeners.add(push)
    return () => listeners.delete(push)
  }
  const snapshot = (scope) => ({ session: chat(scope?.sessionId), ledger })

  ctx.inject(['dshGo'], (ctx) => {
    ctx.dshGo.panel('usage', {
      view: (scope, caps) => usageView(scope, caps),
      data: (scope, emit) => watch(() => emit(usageData(snapshot(scope)))),
      actions: {
        copy: (scope, event) => [
          { type: 'copy', text: summaryText(usageData(snapshot(scope)), event?.locale) },
          { type: 'toast', text: words(event?.locale).copied },
        ],
      },
    })
    ctx.dshGo.strip('today', (scope, emit, caps) => watch(() => emit(stripData(snapshot(scope), caps?.locale))))
  })
}
