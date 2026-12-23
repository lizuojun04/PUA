export const insert = (text) => ({ type: 'insert', text })
export const command = (name, args) => (args === undefined ? { type: 'command', name } : { type: 'command', name, args })
export const open = (page) => ({ type: 'open', page })
export const openPanel = (id) => ({ type: 'open', page: `panel:${id}` })
export const link = (url) => ({ type: 'link', url })
export const toast = (text) => ({ type: 'toast', text })
export const copy = (text) => ({ type: 'copy', text })
export const refresh = (id) => (id === undefined ? { type: 'refresh' } : { type: 'refresh', id })
export const patch = (data, id) => (id === undefined ? { type: 'patch', data } : { type: 'patch', data, id })

export const pickFile = (action, { maxFiles = 1 } = {}) => ({ type: 'pickFile', action, maxFiles })
export const pickImage = (action, { maxFiles = 1 } = {}) => ({ type: 'pickImage', action, maxFiles })

export const deferred = (work, { label, timeoutMs } = {}) => ({
  pending: label === undefined && timeoutMs === undefined ? true : { ...(label === undefined ? {} : { label }), ...(timeoutMs === undefined ? {} : { timeoutMs }) },
  result: work,
})
