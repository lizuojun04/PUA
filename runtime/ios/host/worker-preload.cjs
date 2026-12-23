'use strict';

const workers = require('node:worker_threads');
const { syncBuiltinESMExports } = require('node:module');
const NativeWorker = workers.Worker;
workers.Worker = class Worker extends NativeWorker {
  constructor(filename, options) {
    const effective = { ...options, trackUnmanagedFds: false };
    if (Array.isArray(effective.execArgv)) {
      effective.execArgv = ['--require', __filename, ...effective.execArgv];
    }
    super(filename, effective);
  }
};
syncBuiltinESMExports();
