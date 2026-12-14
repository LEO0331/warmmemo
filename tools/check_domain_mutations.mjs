import { spawnSync } from 'node:child_process';
import { readFileSync, writeFileSync, appendFileSync } from 'node:fs';

const mutants = [
  ['allow pending to complete', 'lib/domain/order_workflow.dart',
    'CaseStatus.pending: {CaseStatus.pending, CaseStatus.received}', 'CaseStatus.pending: {CaseStatus.pending, CaseStatus.received, CaseStatus.complete}'],
  ['allow paid regression', 'lib/domain/order_workflow.dart',
    'OrderPaymentStatus.paid: {OrderPaymentStatus.paid}', 'OrderPaymentStatus.paid: {OrderPaymentStatus.paid, OrderPaymentStatus.failed}'],
  ['ignore delivery gate', 'lib/domain/order_workflow.dart',
    'paid && deliveredDone && order.deliverySchedule.length <= 3', 'paid && order.deliverySchedule.length <= 3'],
  ['ignore payment gate', 'lib/domain/order_workflow.dart',
    'paid && deliveredDone && order.deliverySchedule.length <= 3', 'deliveredDone && order.deliverySchedule.length <= 3'],
  ['allow oversized schedule', 'lib/domain/order_workflow.dart',
    'paid && deliveredDone && order.deliverySchedule.length <= 3', 'paid && deliveredDone'],
  ['reverse financial target comparison', 'lib/features/final_countdown/financial_footing_model.dart',
    'return available < required', 'return available > required'],
];

function run() {
  const result = spawnSync('flutter', [
    'test', '--no-pub', '--machine', 'test/business_integrity_test.dart',
    '--name', 'PR C contracts',
  ], { encoding: 'utf8', timeout: 120_000, maxBuffer: 16 * 1024 * 1024 });
  if (result.error || result.signal) throw new Error('Mutation test runner did not complete');
  const events = result.stdout.split(/\r?\n/).flatMap(line => {
    try { return [JSON.parse(line)]; } catch { return []; }
  });
  const contractIds = new Set(events.filter(event => event.type === 'testStart' &&
    event.test?.name?.startsWith('PR C contracts')).map(event => event.test.id));
  const assertionFailure = events.some(event => event.type === 'error' &&
    event.isFailure === true && contractIds.has(event.testID));
  const completed = events.filter(event => event.type === 'testDone' &&
    contractIds.has(event.testID) && event.result === 'success' && !event.skipped);
  const passed = result.status === 0 && contractIds.size === 4 && completed.length === 4 &&
    events.some(event => event.type === 'done' && event.success === true);
  if (!passed && !assertionFailure) {
    console.error(result.stderr);
    for (const event of events.filter(event => event.type === 'error')) console.error(event.error);
    console.error('Contract test counts:', contractIds.size, completed.length);
  }
  return { passed, assertionFailure: result.status !== 0 && assertionFailure, status: result.status };
}

if (!run().passed) throw new Error('Unmodified contract suite did not pass');
const rows = [];
for (const [name, path, before, after] of mutants) {
  const clean = spawnSync('git', ['diff', '--quiet', 'HEAD', '--', path]);
  if (clean.status !== 0) throw new Error('Refusing to mutate a dirty source: ' + path);
  const original = readFileSync(path, 'utf8');
  if (original.split(before).length !== 2) throw new Error('Mutation target changed: ' + name);
  let result;
  try {
    writeFileSync(path, original.replace(before, after));
    result = run();
  } finally {
    writeFileSync(path, original);
  }
  const status = result.passed ? 'survived' : result.assertionFailure ? 'killed' : 'invalid';
  rows.push([name, status]);
  console.log(name + ': ' + status);
}
const report = ['## Targeted domain mutation checks', '', '| Mutant | Result |', '| --- | --- |',
  ...rows.map(row => '| ' + row.join(' | ') + ' |')].join('\n') + '\n';
if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, report);
if (rows.some(([, result]) => result !== 'killed')) process.exitCode = 1;
