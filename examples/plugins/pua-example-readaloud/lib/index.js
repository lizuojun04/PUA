// read-aloud plugin calls its TTS engine in media() — on the Host, e.g. http://127.0.0.1:8765 —
import { createReadings } from './reading.js'

export const name = 'pua-example-readaloud'

export function apply(ctx) {
  const readings = createReadings()

  ctx.inject(['dshGo'], (ctx) => {
    ctx.dshGo.on('read', (scope, event) => {
      const key = readings.begin(scope, scope.message)
      if (!key) return { toast: event?.locale?.startsWith('zh') === false ? 'Nothing to read in this reply' : '这条回复没有可读的文字' }
      return [
        { type: 'audio', op: 'play', instance: 'reading', src: 'media:speech', key },
        { type: 'voice', op: 'start', instance: 'reading' },
        { type: 'overlay', op: 'show', instance: 'reading', id: 'subtitle' },
      ]
    })

    ctx.dshGo.media('speech', (scope, { key }) => {
      const body = readings.clip(scope, key)
      if (!body) throw new Error('no such reading')
      return { body, contentType: 'audio/wav' }
    })

    ctx.dshGo.micro('caption', { data: (scope, emit) => readings.watch(scope, emit) })

    ctx.dshGo.onCapability((scope, event) => {
      if (event.event === 'voice.speechStart' || event.event.startsWith('audio.')) readings.end(scope)
    })
  })
}
