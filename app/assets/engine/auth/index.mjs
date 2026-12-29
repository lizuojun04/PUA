// SPDX-License-Identifier: MIT

import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'

import { AuthBridge } from './bridge.mjs'

const GUEST_DSH_BIN = '/opt/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js'

async function hostImport(specifier) {
  const anchors = [process.argv[1], GUEST_DSH_BIN].filter((anchor) => typeof anchor === 'string' && anchor.length > 0)
  const failures = []
  for (const anchor of anchors) {
    try {
      return await import(pathToFileURL(createRequire(anchor).resolve(specifier)).href)
    } catch (error) {
      failures.push(`${anchor}: ${error?.code ?? error?.message ?? error}`)
    }
  }
  try {
    return await import(specifier)
  } catch (error) {
    failures.push(`bare: ${error?.code ?? error?.message ?? error}`)
  }
  throw new Error(`dsh-app auth: cannot load ${specifier} from the DSH install (${failures.join('; ')})`)
}

const { TypertRemoteService, Remote, RemoteError } = await hostImport('@deepseek-ai/dsh-typert-protocol')

const REMOTE_METHODS = ['list', 'usage', 'begin', 'poll', 'answer', 'cancel', 'signOut']
const markRemoteMethods = []

export default class AppAuth extends TypertRemoteService {
  static inject = ['credentials', 'authorization']
  #siwc

  constructor(ctx) {
    super(ctx, 'appAuth')
    for (const mark of markRemoteMethods) mark.call(this)
    this.bridge = new AuthBridge({ get: (name) => ctx.get(name), RemoteError, siwc: () => this.#siwc })
    ctx.effect(() => () => this.bridge.dispose(), 'appAuth: sign-in attempts')
    let oauthReady
    const openOAuth = async () => {
      const { openSiwcStore } = await import('./siwc/store.mjs')
      const storage = await openSiwcStore()
      if (!storage) return null
      const { createSiwcOAuth } = await import('./siwc/oauth.mjs')
      return createSiwcOAuth({
        ...storage, fetch: globalThis.fetch,
        onGrantLost: () => this.#siwc?.invalidate({ stopRequests: false }),
      })
    }
    ctx.inject(['llm'], async (owner) => {
      let active = true
      let registration
      owner.effect(() => () => {
        active = false
        if (registration && this.#siwc?.invalidate === registration.invalidate) {
          this.#siwc = undefined
          this.bridge.withdrawOpenAiAttempt()
        }
        registration?.dispose()
      }, 'appAuth: OpenAI channel')
      try {
        const oauth = await (oauthReady ??= openOAuth())
        if (!oauth || !active) return
        const { registerSiwcProvider } = await import('./siwc/provider.mjs')
        if (!active) return
        registration = registerSiwcProvider({ llm: owner.llm, oauth, getAttachments: () => owner.get('attachments') })
        this.#siwc = { oauth, invalidate: registration.invalidate }
      } catch {
        if (active) console.error('[dsh-app auth] OpenAI channel initialization failed')
      }
    })
  }

  list() {
    return this.bridge.list()
  }

  usage(provider) {
    return this.bridge.usage(provider)
  }

  begin(provider, newAccount) {
    return this.bridge.begin(provider, newAccount)
  }

  poll(attemptId) {
    return this.bridge.poll(attemptId)
  }

  answer(attemptId, value) {
    return this.bridge.answer(attemptId, value)
  }

  cancel(attemptId) {
    return this.bridge.cancel(attemptId)
  }

  signOut(provider) {
    return this.bridge.signOut(provider)
  }
}

for (const name of REMOTE_METHODS) {
  Remote(AppAuth.prototype[name], {
    kind: 'method',
    name,
    static: false,
    private: false,
    addInitializer: (initializer) => markRemoteMethods.push(initializer),
  })
}
