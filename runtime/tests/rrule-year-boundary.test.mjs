import assert from 'node:assert/strict';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

const prefix = process.env.DSH_PREFIX;
if (!prefix) throw Error('Set DSH_PREFIX to an isolated patched candidate, not a live Host');
const root = resolve(prefix);
const { default: rrule } = await import(pathToFileURL(join(
  root, 'node_modules/rrule/dist/es5/rrule.js',
)));
const { RRule } = await import(pathToFileURL(join(
  root, 'node_modules/@deepseek-ai/dsh-util-time/lib/index.js',
)));

const cases = [
  {
    name: 'week 52 includes the Saturday that spills into the next year',
    expression: 'DTSTART:20371226T090000Z\n' +
      'RRULE:FREQ=YEARLY;BYWEEKNO=52;BYDAY=SA;UNTIL=20390101T090000Z',
    from: '2038-12-31T00:00:00.000Z',
    to: '2039-01-02T23:59:59.999Z',
    expected: ['2039-01-01T09:00:00.000Z'],
  },
  {
    name: 'week 53 does not invent an occurrence after a 52-week year',
    expression: 'DTSTART:20330101T090000Z\n' +
      'RRULE:FREQ=YEARLY;BYWEEKNO=53;BYDAY=SA;UNTIL=20390101T090000Z',
    from: '2038-12-31T00:00:00.000Z',
    to: '2039-01-02T23:59:59.999Z',
    expected: [],
  },
  {
    name: 'a genuine week 53 still reaches the following January',
    expression: 'DTSTART:20330101T090000Z\n' +
      'RRULE:FREQ=YEARLY;BYWEEKNO=53;BYDAY=SA;UNTIL=20380102T090000Z',
    from: '2038-01-01T00:00:00.000Z',
    to: '2038-01-03T23:59:59.999Z',
    expected: ['2038-01-02T09:00:00.000Z'],
  },
  {
    name: 'the previous year week count follows a Sunday week start',
    expression: 'DTSTART:20251226T090000Z\n' +
      'RRULE:FREQ=YEARLY;WKST=SU;BYWEEKNO=52;BYDAY=FR;UNTIL=20270101T090000Z',
    from: '2026-12-31T00:00:00.000Z',
    to: '2027-01-02T23:59:59.999Z',
    expected: ['2027-01-01T09:00:00.000Z'],
  },
  {
    name: 'a leap destination year retains the preceding year week 52',
    expression: 'DTSTART:20261226T090000Z\n' +
      'RRULE:FREQ=YEARLY;BYWEEKNO=52;BYDAY=SA;UNTIL=20280101T090000Z',
    from: '2027-12-31T00:00:00.000Z',
    to: '2028-01-02T23:59:59.999Z',
    expected: ['2028-01-01T09:00:00.000Z'],
  },
];

for (const { name, expression, from, to, expected } of cases) {
  test(name, () => {
    const parsed = RRule.parse(expression, { rejectIneffectiveSetPositions: true });
    assert.equal(parsed.kind, 'accepted', parsed.detail);
    assert.equal(parsed.rule.expression, expression);
    const between = rrule.rrulestr(expression)
      .between(new Date(from), new Date(to), true)
      .map((date) => date.toISOString());
    const next = parsed.rule.next(Date.parse(from));
    assert.deepEqual({ between, next }, { between: expected, next: expected[0] });
  });
}
