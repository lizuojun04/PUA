import { normalize, splitPending } from './bridge/effects.js'

export function checkEffects(result, options = {}) {
  return normalize(result, { panels: new Set(options.panels ?? []), source: options.source, deferred: options.deferred === true, capabilities: options.capabilities, userGesture: options.userGesture === true, fileResult: options.fileResult === true })
}

export function checkPending(result) {
  return splitPending(result)
}
