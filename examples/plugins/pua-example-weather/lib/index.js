import { defineTool } from '@deepseek-ai/dsh-tools'
import { fetchForecast } from './open-meteo.js'
import { forecastText, forecastView } from './view.js'

export const name = 'pua-example-weather'
export const inject = ['tools']

const nullableNumber = { oneOf: [{ type: 'number' }, { type: 'null' }] }

const CARD_MAX_BYTES = 8 * 1024

function toolCard(build) {
  return (args, value) => {
    try {
      const text = JSON.stringify(build(args, value))
      if (text === undefined || Buffer.byteLength(text, 'utf8') > CARD_MAX_BYTES) return {}
      return { 'pua/view': JSON.parse(text) }
    } catch {
      return {}
    }
  }
}

export function apply(ctx) {
  ctx.tools.register(defineTool({
    name: 'weather_forecast',
    host: 'independent',
    description:
      'Daily weather forecast for a city: conditions, high/low temperature and chance of rain, 1-7 days. ' +
      'Use it when the user asks about the weather. The user sees the result as a card, so do not repeat every number.',
    parameters: {
      city: { type: 'string', required: true, description: 'City name, e.g. "Tokyo" or "杭州".' },
      days: { type: 'integer', description: 'How many days, 1-7. Default 3.' },
      language: { type: 'string', enum: ['zh', 'en'], description: "Language of the user's message. Default zh." },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        properties: {
          city: { type: 'string', required: true },
          region: { type: 'string', required: true },
          language: { type: 'string', enum: ['zh', 'en'], required: true },
          days: {
            type: 'array',
            required: true,
            items: {
              type: 'object',
              additionalProperties: false,
              properties: {
                date: { type: 'string', required: true },
                high: { ...nullableNumber, required: true },
                low: { ...nullableNumber, required: true },
                rain: { ...nullableNumber, required: true },
                code: { ...nullableNumber, required: true },
              },
            },
          },
        },
      },
      render: (_args, value) => [{ type: 'text', text: forecastText(value) }],
      presentationMeta: toolCard((_args, value) => forecastView(value)),
    },
    timeoutMs: 30000,
    isConcurrencySafe: () => true,
    execute: (args, exec) => fetchForecast(args, { signal: exec.signal }),
  }))
}
