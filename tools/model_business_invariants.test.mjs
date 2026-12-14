import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const spec = JSON.parse(readFileSync(new URL('../test/fixtures/business_contract.json', import.meta.url), 'utf8'));

test('bounded order state exploration preserves paid/delivered completion and terminal payment', () => {
  const initial = { status: 'pending', payment: 'awaiting_checkout', delivered: false };
  const seen = new Map([[JSON.stringify(initial), initial]]);
  const queue = [initial];
  let edges = 0;
  while (queue.length) {
    const current = queue.shift();
    for (const status of spec.caseGraph[current.status]) {
      for (const payment of spec.paymentGraph[current.payment]) {
        for (const delivered of [false, true]) {
          if (status === 'complete' && !(payment === 'paid' && delivered)) continue;
          assert.ok(current.payment !== 'paid' || payment === 'paid');
          assert.ok(status !== 'complete' || (payment === 'paid' && delivered));
          const next = { status, payment, delivered };
          const key = JSON.stringify(next);
          edges++;
          if (!seen.has(key)) { seen.set(key, next); queue.push(next); }
        }
      }
    }
  }
  assert.equal(seen.size, 25);
  assert.equal(edges, 197);
  console.log('order model states:', seen.size, 'edges:', edges);
});

test('bounded two-actor optimistic debit model conserves balance under stale snapshots and replay', () => {
  // Two logical operation IDs, two tokens, two actors with read/commit phases.
  // A commit uses the observed revision or retries; acknowledged and lost
  // responses are both represented by the ability to retry the same ID.
  const initial = { balance: 2, ledger: [], revision: 0, reads: [null, null] };
  const key = state => JSON.stringify(state);
  const queue = [initial];
  const seen = new Set([key(initial)]);
  let edges = 0;
  while (queue.length) {
    const state = queue.shift();
    assert.equal(state.balance + state.ledger.length, 2);
    assert.ok(state.balance >= 0);
    assert.equal(new Set(state.ledger).size, state.ledger.length);
    for (let actor = 0; actor < 2; actor++) {
      const add = next => {
        edges++;
        const encoded = key(next);
        if (!seen.has(encoded)) { seen.add(encoded); queue.push(next); }
      };
      for (const operation of ['a', 'b']) {
        const reads = state.reads.slice();
        reads[actor] = { operation, revision: state.revision };
        add({ ...state, reads });
      }
      const observed = state.reads[actor];
      if (observed === null) continue;
      const reads = state.reads.slice();
      reads[actor] = null;
      if (observed.revision !== state.revision || state.ledger.includes(observed.operation) || state.balance === 0) {
        add({ ...state, reads });
      } else {
        add({ ...state, reads, balance: state.balance - 1, revision: state.revision + 1,
          ledger: [...state.ledger, observed.operation].sort() });
      }
    }
  }
  assert.equal(seen.size, 84);
  assert.equal(edges, 464);
  console.log('wallet model states:', seen.size, 'edges:', edges);
});
