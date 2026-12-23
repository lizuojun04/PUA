#!/usr/bin/env node
import { main } from '../lib/check.js'

process.stdout.on('error', (e) => {
  if (e.code !== 'EPIPE') throw e
})
process.exitCode = await main(process.argv.slice(2))
