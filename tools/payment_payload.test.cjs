const assert = require('node:assert/strict');
const test = require('node:test');
const { validateInvoicePayload, RequestError } = require('../functions/payment_payload.cjs');

test('invoice payload accepts only known whole-number catalog amounts and trusted identity', () => {
  const identity = { uid: 'fixture', email: 'fixture@example.invalid' };
  const valid = { name: 'Fixture', amountCents: 220000, provider: 'stripe' };
  assert.equal(validateInvoicePayload(valid, identity).planCode, 'family');
  assert.equal(validateInvoicePayload({ ...valid, amountCents: 150000 }, identity).planCode, 'nature');
  for (const bad of [null, [], {}, { ...valid, amountCents: '220000' }, { ...valid, provider: ['stripe'] }, { ...valid, name: {} }, { ...valid, currency: 'usd' }]) {
    assert.throws(() => validateInvoicePayload(bad, identity), RequestError);
  }
  assert.throws(() => validateInvoicePayload(valid, { email: identity.email }), RequestError);
});

test('LINE Pay uses a strict sandbox-only request contract', async () => {
  const { validateLinePayPayload, experimentalLinePayEnabled } = await import('../server/src/payment_payload.js');
  const valid = { amount: 120000, orderId: 'test-123', description: 'Fixture' };
  assert.deepEqual(validateLinePayPayload(valid), { ok: true, currency: 'TWD', ...valid });
  for (const bad of [null, [], {}, { ...valid, amount: '120000' }, { ...valid, currency: ['TWD'] }, { ...valid, orderId: '../bad' }, { ...valid, description: {} }, { ...valid, amount: 12 }]) {
    assert.equal(validateLinePayPayload(bad).ok, false);
  }
  assert.equal(experimentalLinePayEnabled('production', 'true'), false);
  assert.equal(experimentalLinePayEnabled('development', undefined), false);
  assert.equal(experimentalLinePayEnabled('development', 'true'), true);
});
