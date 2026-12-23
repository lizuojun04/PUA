const isObject = (v) => typeof v === 'object' && v !== null && !Array.isArray(v)
const isFormula = (v) => isObject(v) && Object.keys(v).length === 1
  && Object.prototype.hasOwnProperty.call(v, '=') && typeof v['='] === 'string'

export const isBinding = (v) => isObject(v) && Object.keys(v).length === 1 && typeof v.$ === 'string'

export function bind(path) {
  const p = String(path)
  return { $: p === 'data' || p.startsWith('data.') || p.startsWith('data[') ? p : `data.${p}` }
}

function node(type, props) {
  const out = { type }
  for (const [k, v] of Object.entries(props ?? {})) if (v !== undefined && k !== 'type') out[k] = v
  return out
}

const listOr = (type, field) => (a, b) =>
  Array.isArray(a) || isBinding(a) ? node(type, { ...b, [field]: a }) : node(type, a)

const valueOr = (type, field) => (a, b) =>
  isObject(a) && !isBinding(a) && !isFormula(a) ? node(type, a) : node(type, { ...b, [field]: a })


export const stack = listOr('stack', 'children')
export const row = listOr('row', 'children')


export const text = valueOr('text', 'text')
export const metric = (props) => node('metric', props)
export const chart = (props) => node('chart', props)
export const compare = listOr('compare', 'items')
export const steps = listOr('steps', 'items')
export const callout = valueOr('callout', 'text')
export const options = (props) => node('options', props)
export const confirm = (a, b) => (typeof a === 'string' ? node('confirm', { ...b, id: a }) : node('confirm', a))


export const list = listOr('list', 'items')
export const keyValue = listOr('keyValue', 'items')
export const progress = valueOr('progress', 'value')
export const table = (props) => node('table', props)
export const actions = listOr('actions', 'items')
export const image = valueOr('image', 'src')

export const textField = (props) => node('textField', props)
export const number = (props) => node('number', props)
export const stepper = (props) => node('stepper', props)
export const toggle = (props) => node('toggle', props)
export const slider = (props) => node('slider', props)
export const select = (props) => node('select', props)
export const segmented = (props) => node('segmented', props)
export const chips = (props) => node('chips', props)
export const date = (props) => node('date', props)
export const time = (props) => node('time', props)
export const rating = (props) => node('rating', props)
export const form = (props) => node('form', props)
export const tabs = (props) => node('tabs', props)
export const collapsible = (props) => node('collapsible', props)
export const accordion = (props) => node('accordion', props)
export const carousel = (props) => node('carousel', props)
export const timeline = (props) => node('timeline', props)
export const grid = (props) => node('grid', props)
export const badge = (props) => node('badge', props)
export const tag = (props) => node('tag', props)
export const avatar = (props) => node('avatar', props)
export const codeBlock = (props) => node('codeBlock', props)
export const divider = (props) => node('divider', props)
export const spacer = (props) => node('spacer', props)
export const emptyState = (props) => node('emptyState', props)
export const gallery = (props) => node('gallery', props)

export const action = (id, args) => (args === undefined ? id : { id, args })

export const V1_COMPONENTS = Object.freeze([
  'stack', 'row', 'text', 'metric', 'chart', 'compare', 'steps', 'callout', 'options', 'confirm',
  'list', 'keyValue', 'progress', 'table', 'actions', 'image',
])

export const COMPONENTS = Object.freeze([
  ...V1_COMPONENTS,
  'textField', 'number', 'stepper', 'toggle', 'slider', 'select', 'segmented', 'chips', 'date', 'time', 'rating',
  'form', 'tabs', 'collapsible', 'accordion', 'carousel', 'timeline', 'grid', 'badge', 'tag', 'avatar', 'codeBlock', 'divider', 'spacer',
  'emptyState', 'gallery',
])

export function* walkView(view) {
  const stack = [view]
  while (stack.length > 0) {
    const n = stack.pop()
    if (!isObject(n) || typeof n.type !== 'string') continue
    yield n
    const children = Array.isArray(n.children) ? n.children : []
    const sections = Array.isArray(n.items) ? n.items.flatMap((item) => Array.isArray(item?.children) ? item.children : []) : []
    const nested = [...children, ...sections]
    for (let i = nested.length - 1; i >= 0; i--) stack.push(nested[i])
  }
}
