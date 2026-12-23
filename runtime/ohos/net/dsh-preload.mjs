import { isMainThread } from 'node:worker_threads';
import { bootstrapDshNetwork } from './bootstrap.mjs';
import { installFetch } from './fetch.mjs';

if (isMainThread) bootstrapDshNetwork(process.argv[1]);
else installFetch();
