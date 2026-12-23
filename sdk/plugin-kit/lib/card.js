export const VIEW_KEY = 'pua/view'

export const CARD_MAX_BYTES = 8 * 1024

export function toLosslessJson(value) {
  let text
  try {
    text = JSON.stringify(value)
  } catch {
    return undefined
  }
  return text === undefined ? undefined : JSON.parse(text)
}

export function jsonBytes(value) {
  const text = JSON.stringify(value)
  return text === undefined ? 0 : Buffer.byteLength(text, 'utf8')
}

export function toolCard(build, options = {}) {
  const maxBytes = options.maxBytes ?? CARD_MAX_BYTES
  return (args, value) => {
    let extra = {}
    try {
      if (options.meta) extra = toLosslessJson(options.meta(args, value)) ?? {}
      if (typeof extra !== 'object' || extra === null || Array.isArray(extra)) extra = {}
    } catch (error) {
      options.onError?.(error)
      extra = {}
    }
    try {
      const view = toLosslessJson(build(args, value))
      if (view === undefined || view === null) return extra
      if (jsonBytes(view) > maxBytes) {
        options.onError?.(new RangeError(`tool card is ${jsonBytes(view)} bytes, over ${maxBytes}`))
        return extra
      }
      return { ...extra, [VIEW_KEY]: view }
    } catch (error) {
      options.onError?.(error)
      return extra
    }
  }
}

export function viewOfMeta(meta) {
  if (typeof meta !== 'object' || meta === null || Array.isArray(meta)) return undefined
  return  (meta)[VIEW_KEY]
}
