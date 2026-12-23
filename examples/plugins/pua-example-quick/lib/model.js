export function defaultModel(ctx) {
  try {
    const selection = ctx.get('agentDefaultModel')?.currentSelection?.()
    const llm = ctx.get('llm')
    if (typeof selection?.provider !== 'string' || typeof selection?.model !== 'string') return undefined
    if (typeof llm?.prepareCall !== 'function') return undefined
    return { llm, provider: selection.provider, model: selection.model, reasoningEffort: selection.reasoningEffort }
  } catch {
    return undefined
  }
}

export async function complete(route, system, text, signal) {
  const prepared = await route.llm.prepareCall({
    provider: route.provider, model: route.model, maxTokens: 2048,
    ...(route.reasoningEffort === undefined ? {} : { reasoningEffort: route.reasoningEffort }),
  }, signal)
  const options = { ...prepared.config, system, messages: [{ role: 'user', content: [{ type: 'text', text }] }], signal }
  let reply = ''
  let finish
  for await (const chunk of prepared.stream(options)) {
    signal?.throwIfAborted()
    if (chunk.type === 'text-delta') reply += chunk.text
    else if (chunk.type === 'finish') finish = chunk.reason
  }
  if (finish?.kind !== 'stop' && finish?.kind !== 'max-tokens') throw new Error(`model call ended with ${finish?.kind ?? 'no finish'}`)
  if (reply.trim() === '') throw new Error('empty reply')
  return reply.trim()
}
