import { readFileSync, writeFileSync } from 'node:fs';

const [source, output, retired] = process.argv.slice(2);
if (!retired || ['pet', 'theme'].includes(retired)) throw new Error('Expected a retired workshop kind');
const state = JSON.parse(readFileSync(source, 'utf8'));
if (state.schema !== 1) throw new Error('Expected workshop state schema 1');
const submissions = new Set(state.submissions.filter(s => s.metadata.kind === retired).map(s => s.submissionId));
const reports = new Set(state.reports.filter(r => r.kind === retired).map(r => r.reportId));
const keep = row => row.kind !== retired;
state.submissions = state.submissions.filter(s => !submissions.has(s.submissionId));
state.releases = state.releases.filter(keep);
state.withdrawn = state.withdrawn.filter(keep);
state.reports = state.reports.filter(keep);
state.current = state.current.filter(id => !submissions.has(id));
state.audit = state.audit.filter(e => !submissions.has(e.submissionId) && !reports.has(e.reportId) &&
  !e.releaseId?.startsWith(retired + '/'));
writeFileSync(output, JSON.stringify(state), { flag: 'wx', mode: 0o600 });
