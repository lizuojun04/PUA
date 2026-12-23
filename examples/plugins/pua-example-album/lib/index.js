import { STICKERS, albumView, words } from './view.js'

export const name = 'pua-example-album'

export function apply(ctx) {
  const state = { stickers: [...STICKERS] }
  ctx.inject(['dshGo'], (ctx) => {
    ctx.dshGo.panel('album', {
      view: (_scope, caps) => albumView(state, caps),
      actions: {
        pick: (_scope, event) => {
          const id = event?.value?.id
          if (!STICKERS.includes(id)) return []
          const w = words(event?.locale)
          return [
            { type: 'insert', text: `[${w.pictures[id][0]}]` },
            { type: 'toast', text: w.pick },
          ]
        },
        clear: () => {
          state.stickers = []
          return [{ type: 'refresh' }]
        },
        restore: () => {
          state.stickers = [...STICKERS]
          return [{ type: 'refresh' }]
        },
      },
    })
  })
}
