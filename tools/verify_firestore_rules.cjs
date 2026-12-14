const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { after, before, test } = require('node:test');
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require('@firebase/rules-unit-testing');
const { collection, doc, getDoc, getDocs, setDoc, updateDoc, writeBatch, serverTimestamp, runTransaction, deleteDoc, collectionGroup, query, orderBy, documentId, limit, startAfter } = require('firebase/firestore');

const contract = JSON.parse(readFileSync(join(__dirname, '..', 'test', 'fixtures', 'business_contract.json'), 'utf8'));
const plans = contract.catalog;
const userId = 'customer-fixture';
const ownerPaths = ['users/customer-fixture/orders', 'orders'];
let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-warmmemo-rules',
    firestore: {
      host: '127.0.0.1',
      port: Number(process.env.WARMMEMO_RULES_EMULATOR_PORT || 18883),
      rules: readFileSync(join(__dirname, '..', 'firestore.rules'), 'utf8'),
    },
  });
  await env.clearFirestore();
});

after(async () => {
  await env?.cleanup();
});

function checkoutOrder([planName, priceAmount, priceLabel] = plans[0]) {
  return {
    schemaVersion: 2,
    planName,
    priceLabel,
    priceAmount,
    status: 'pending',
    createdAt: '2026-11-17T01:00:00.000',
    userId,
    companyName: null,
    contactNumber: null,
    agentName: null,
    notes: null,
    paymentProvider: 'stripe',
    paymentStatus: 'awaiting_checkout',
    invoiceId: null,
    checkoutUrl: null,
    paymentCurrency: 'twd',
    paidAt: null,
    paymentIntentId: null,
    verifiedBy: null,
    verifiedAt: null,
    verificationNote: null,
    verificationLogs: [],
    proposal: null,
    vendorAssignment: null,
    materialSelection: null,
    deliverySchedule: [],
  };
}

function checkoutUpdate(orderId) {
  return {
    paymentStatus: 'checkout_created',
    invoiceId: `hosted_${orderId}`,
    checkoutUrl: `https://buy.stripe.com/test_link?client_reference_id=${orderId}`,
  };
}

test('both order paths accept the current plan payload and hosted checkout', async () => {
  const owner = env.authenticatedContext(userId).firestore();
  const other = env.authenticatedContext('another-customer').firestore();
  for (const path of ownerPaths) {
    for (const [index, plan] of plans.entries()) {
      const id = `plan-${index}`;
      const ref = doc(owner, path, id);
      await assertSucceeds(setDoc(ref, checkoutOrder(plan)));
      await assertSucceeds(updateDoc(ref, checkoutUpdate(id)));
      await assertSucceeds(updateDoc(ref, checkoutUpdate(id)));
      await assertSucceeds(getDoc(ref));
      await assertFails(getDoc(doc(other, path, id)));
    }
  }
});

test('both order paths allow proposal writes while preserving confirmed payments', async () => {
  const owner = env.authenticatedContext(userId).firestore();
  const operator = env.authenticatedContext('claim-operator', { admin: true }).firestore();
  for (const path of ownerPaths) {
    const id = 'confirmed-payment';
    const ref = doc(owner, path, id);
    await assertSucceeds(setDoc(ref, checkoutOrder()));
    await assertSucceeds(updateDoc(ref, checkoutUpdate(id)));
    const operatorRef = doc(operator, path, id);
    await assertSucceeds(updateDoc(operatorRef, { paymentStatus: 'failed' }));
    await assertSucceeds(updateDoc(ref, checkoutUpdate(id)));
    await assertSucceeds(updateDoc(operatorRef, { paymentStatus: 'paid' }));
    await assertSucceeds(updateDoc(ref, { proposal: { note: '提案確認' } }));
    await assertFails(updateDoc(ref, { paymentStatus: 'cancelled' }));
    const snapshot = await assertSucceeds(getDoc(ref));
    assert.equal(snapshot.data().paymentStatus, 'paid');
  }
});

test('current legacy administrators can backfill old root and nested orders', async () => {
  const operatorId = 'legacy-operator';
  await env.withSecurityRulesDisabled(async (context) => {
    const firestore = context.firestore();
    await setDoc(doc(firestore, 'users', operatorId), { role: 'admin' });
    for (const path of ownerPaths) {
      await setDoc(doc(firestore, path, 'legacy-order'), {
        schemaVersion: 1,
        userId,
        priceLabel: 'NT$ 120,000',
      });
      await setDoc(doc(firestore, path, 'legacy-complete-order'), {
        ...checkoutOrder(),
        schemaVersion: 1,
        status: 'complete',
      });
    }
  });
  const operator = env.authenticatedContext(operatorId).firestore();
  await assertSucceeds(setDoc(doc(operator, 'admins', operatorId), {}));
  for (const path of ownerPaths) {
    const ref = doc(operator, path, 'legacy-order');
    await assertSucceeds(updateDoc(ref, { schemaVersion: 2, priceAmount: 120000 }));
    await assertSucceeds(getDoc(ref));
    const completedRef = doc(operator, path, 'legacy-complete-order');
    await assertSucceeds(updateDoc(completedRef, { schemaVersion: 2 }));
    const owner = env.authenticatedContext(userId).firestore();
    await assertFails(updateDoc(doc(owner, path, 'legacy-complete-order'),
      checkoutUpdate('legacy-complete-order')));
  }
  await assertFails(updateDoc(doc(operator, 'orders', 'legacy-order'), {
    userId: 'different-customer',
  }));
  await env.withSecurityRulesDisabled(async (context) => {
    await updateDoc(doc(context.firestore(), 'users', operatorId), { role: 'user' });
  });
  await assertFails(getDoc(doc(operator, 'orders', 'legacy-order')));
});

test('public memorials support anonymous slug reads and administrator listing', async () => {
  const owner = env.authenticatedContext(userId).firestore();
  const visitor = env.unauthenticatedContext().firestore();
  const operator = env.authenticatedContext('claim-operator', { admin: true }).firestore();
  const slug = 'memorial-rule-fixture';
  await assertSucceeds(setDoc(doc(owner, 'public_memorials', slug), { publicationVersion: 2, slug, ownerUid: userId, name: 'Fixture', updatedAt: serverTimestamp() }));
  await assertSucceeds(getDoc(doc(visitor, 'public_memorials', slug)));
  await assertFails(getDocs(collection(visitor, 'public_memorials')));
  await assertFails(getDocs(collection(owner, 'public_memorials')));
  await assertSucceeds(getDocs(collection(operator, 'public_memorials')));
});

test('completion requires paid and delivered in both order paths', async () => {
  const owner = env.authenticatedContext(userId).firestore();
  const operator = env.authenticatedContext('claim-operator', { admin: true }).firestore();
  for (const path of ownerPaths) {
    const id = 'completion-guard';
    await assertSucceeds(setDoc(doc(owner, path, id), checkoutOrder()));
    await assertSucceeds(updateDoc(doc(owner, path, id), checkoutUpdate(id)));
    const ref = doc(operator, path, id);
    await assertSucceeds(updateDoc(ref, { status: 'received', paymentStatus: 'paid' }));
    await assertFails(updateDoc(ref, { status: 'complete' }));
    await assertFails(updateDoc(ref, {
      status: 'complete', deliverySchedule: [{ code: 'delivered', status: 'pending' }],
    }));
    await assertSucceeds(updateDoc(ref, {
      status: 'complete', deliverySchedule: [{ code: 'delivered', status: 'done' }],
    }));
    await assertFails(updateDoc(ref, { deliverySchedule: [] }));
    await assertFails(updateDoc(ref, { userId: 'another-customer' }));
  }
});

test('wallet enforces atomic debit and matching unique ledger operation', async () => {
  const uid = 'wallet-fixture';
  await env.withSecurityRulesDisabled(async context => {
    await setDoc(doc(context.firestore(), 'users', uid), { role: 'user', tokenBalance: 2 });
  });
  const owner = env.authenticatedContext(uid).firestore();
  const other = env.authenticatedContext('another-customer').firestore();
  const user = doc(owner, 'users', uid);
  function log(id, before, after) {
    return { operationId: id, type: 'consume', service: 'memorialPreview',
      title: 'Fixture', cost: 1, balanceBefore: before, balanceAfter: after,
      note: null, createdAt: serverTimestamp() };
  }
  function debit(id, before, after, logAfter = after) {
    const batch = writeBatch(owner);
    batch.update(user, { tokenBalance: after, tokenOperationId: id, tokenUpdatedAt: serverTimestamp() });
    batch.set(doc(owner, 'users', uid, 'tokenLogs', id), log(id, before, logAfter));
    return batch.commit();
  }
  await assertFails(updateDoc(user, { tokenBalance: 1, tokenOperationId: 'alone', tokenUpdatedAt: serverTimestamp() }));
  await assertFails(setDoc(doc(owner, 'users', uid, 'tokenLogs', 'alone'), log('alone', 2, 1)));
  await assertFails(debit('mismatch', 2, 1, 0));
  await assertSucceeds(debit('first', 2, 1));
  await assertFails(debit('first', 1, 0));
  await assertFails(updateDoc(doc(owner, 'users', uid, 'tokenLogs', 'first'), { cost: 2 }));
  await assertFails(getDoc(doc(other, 'users', uid, 'tokenLogs', 'first')));
  await assertSucceeds(debit('second', 1, 0));
  await assertFails(debit('third', 0, -1));
  assert.equal((await getDoc(user)).data().tokenBalance, 0);
});

test('shared workflow contract agrees with real authorization in both paths', async () => {
  const operator = env.authenticatedContext('claim-operator', { admin: true }).firestore();
  for (const path of ownerPaths) {
    await env.withSecurityRulesDisabled(async context => {
      const db = context.firestore();
      const batch = writeBatch(db);
      for (const scenario of contract.scenarios) {
        batch.set(doc(db, path, 'contract-' + scenario.id), {
          ...checkoutOrder(),
          status: scenario.fromCase,
          paymentStatus: scenario.fromPayment,
          deliverySchedule: scenario.fromCase === 'complete'
            ? [{ code: 'delivered', status: 'done' }]
            : [],
        });
      }
      await batch.commit();
    });
    for (const scenario of contract.scenarios) {
      const ref = doc(operator, path, 'contract-' + scenario.id);
      const update = {
        status: scenario.toCase,
        paymentStatus: scenario.toPayment,
        deliverySchedule: scenario.schedule,
        // An actual business edit prevents the schema-only/no-op exception.
        notes: 'synthetic contract edit',
      };
      try {
        await (scenario.allowed ? assertSucceeds : assertFails)(updateDoc(ref, update));
      } catch (error) {
        throw new Error(`${path}/${scenario.id}: expected allowed=${scenario.allowed}`, { cause: error });
      }
    }
  }
});

test('catalog golden and malformed catalog combinations are checked at the database boundary', async () => {
  const db = env.authenticatedContext(userId).firestore();
  for (const path of ownerPaths) {
    await assertSucceeds(setDoc(doc(db, path, 'golden-checkout'), contract.goldenCheckout));
    for (const [i, plan] of plans.entries()) {
      await assertFails(setDoc(doc(db, path, 'invalid-price-' + i), {
        ...checkoutOrder(plan), priceAmount: plan[1] + 1,
      }));
      await assertFails(setDoc(doc(db, path, 'invalid-label-' + i), {
        ...checkoutOrder(plan), priceLabel: 'wrong label',
      }));
    }
    await assertFails(setDoc(doc(db, path, 'forged-paid'), {
      ...checkoutOrder(), paymentStatus: 'paid',
    }));
  }
});

test('concurrent real transactions conserve wallet balance and replay only once', async () => {
  const uid = 'concurrent-wallet';
  await env.withSecurityRulesDisabled(async context => {
    await setDoc(doc(context.firestore(), 'users', uid), { role: 'user', tokenBalance: 2 });
  });
  const a = env.authenticatedContext(uid).firestore();
  const b = env.authenticatedContext(uid).firestore();
  async function consume(db, id) {
    const user = doc(db, 'users', uid);
    const ledger = doc(db, 'users', uid, 'tokenLogs', id);
    const debit = () => runTransaction(db, async tx => {
      const balance = (await tx.get(user)).data().tokenBalance;
      const prior = await tx.get(ledger);
      if (prior.exists()) return 'replay';
      if (balance === 0) return 'insufficient';
      tx.update(user, { tokenBalance: balance - 1, tokenOperationId: id, tokenUpdatedAt: serverTimestamp() });
      tx.set(ledger, {
        operationId: id, type: 'consume', service: 'memorialPreview',
        title: 'Synthetic', cost: 1, balanceBefore: balance,
        balanceAfter: balance - 1, note: null, createdAt: serverTimestamp(),
      });
      return 'debit';
    });
    // Mirror TokenWalletService: the rules can reject a stale commit with
    // permission-denied rather than aborted. Never change the operation ID.
    try {
      return await debit();
    } catch (error) {
      if (error.code !== 'permission-denied') throw error;
      return debit();
    }
  }
  const duplicate = await Promise.all([consume(a, 'same'), consume(b, 'same')]);
  assert.deepEqual(duplicate.sort(), ['debit', 'replay']);
  assert.equal((await getDoc(doc(a, 'users', uid))).data().tokenBalance, 1);
  assert.equal((await getDocs(collection(a, 'users', uid, 'tokenLogs'))).size, 1);
  const distinct = await Promise.all([consume(a, 'second'), consume(b, 'third')]);
  assert.deepEqual(distinct.sort(), ['debit', 'insufficient']);
  assert.equal((await getDoc(doc(a, 'users', uid))).data().tokenBalance, 0);
  const logs = (await getDocs(collection(a, 'users', uid, 'tokenLogs'))).docs.map(item => item.data());
  assert.equal(logs.length, 2);
  assert.deepEqual(logs.map(item => item.balanceAfter).sort(), [0, 1]);
});

test('private drafts and unpublishing remain isolated from anonymous and other users', async () => {
  const owner = env.authenticatedContext(userId).firestore();
  const other = env.authenticatedContext('another-customer').firestore();
  const visitor = env.unauthenticatedContext().firestore();
  const draftPath = ['users', userId, 'drafts', 'privacy-fixture'];
  await assertSucceeds(setDoc(doc(owner, ...draftPath), { note: 'synthetic private draft' }));
  await assertFails(getDoc(doc(other, ...draftPath)));
  await assertFails(getDoc(doc(visitor, ...draftPath)));
  const slug = 'unpublish-fixture';
  const publicPath = ['public_memorials', slug];
  await assertSucceeds(setDoc(doc(owner, ...publicPath), { publicationVersion: 2, slug, ownerUid: userId, name: 'Synthetic public name', updatedAt: serverTimestamp() }));
  await assertFails(updateDoc(doc(other, ...publicPath), { ownerUid: 'another-customer' }));
  await assertFails(updateDoc(doc(owner, ...publicPath), { ownerUid: 'another-customer' }));
  await assertSucceeds(getDoc(doc(visitor, ...publicPath)));
  await assertSucceeds(deleteDoc(doc(owner, ...publicPath)));
  assert.equal((await assertSucceeds(getDoc(doc(visitor, ...publicPath)))).exists(), false);
});

test('public memorial schema rejects private fields and hides legacy documents', async () => {
  const owner = env.authenticatedContext(userId).firestore();
  const visitor = env.unauthenticatedContext().firestore();
  const slug = 'consent-fixture';
  const ref = doc(owner, 'public_memorials', slug);
  const payload = { publicationVersion: 2, slug, ownerUid: userId, name: 'Fixture', updatedAt: serverTimestamp() };
  await assertFails(setDoc(ref, { ...payload, willNote: 'private' }));
  await assertFails(setDoc(ref, { ...payload, obituaryCustomNote: 'private' }));
  await assertFails(setDoc(ref, { ...payload, name: 'x'.repeat(41) }));
  await assertFails(setDoc(ref, { ...payload, slug: 'wrong' }));
  await assertSucceeds(setDoc(ref, { ...payload, bio: 'explicitly selected' }));
  await assertSucceeds(setDoc(ref, payload));
  assert.equal((await getDoc(doc(visitor, 'public_memorials', slug))).data().bio, undefined);
  const legacy = 'legacy-private-fixture';
  await env.withSecurityRulesDisabled(async context => {
    await setDoc(doc(context.firestore(), 'public_memorials', legacy), { ownerUid: userId, willNote: 'private' });
  });
  await assertFails(getDoc(doc(visitor, 'public_memorials', legacy)));
  await assertSucceeds(getDoc(doc(owner, 'public_memorials', legacy)));
  await assertSucceeds(setDoc(doc(owner, 'public_memorials', legacy), { ...payload, slug: legacy }));
  await assertSucceeds(getDoc(doc(visitor, 'public_memorials', legacy)));
});

test('bounded collection-group cursor preserves duplicate IDs and deleted cursor position', async () => {
  const operator = env.authenticatedContext('claim-operator', { admin: true }).firestore();
  const date = '2099-01-01T00:00:00.000Z';
  const paths = ['users/page-a/orders/same', 'users/page-b/orders/same', 'orders/page-root'];
  await env.withSecurityRulesDisabled(async context => {
    const db = context.firestore();
    for (const path of paths) await setDoc(doc(db, path), { createdAt: date, userId: 'fixture' });
    await setDoc(doc(db, 'orders/page-legacy'), { userId: 'fixture' });
  });
  const base = collectionGroup(operator, 'orders');
  const order = [orderBy('createdAt', 'desc'), orderBy(documentId(), 'desc')];
  const first = await getDocs(query(base, ...order, limit(2))).catch(error => {
    throw new Error('Chronological first page failed', { cause: error });
  });
  assert.equal(first.size, 2);
  assert.deepEqual(first.docs.map(item => item.ref.path), [paths[1], paths[0]]);
  const last = first.docs.at(-1);
  const path = last.ref.path;
  await assertSucceeds(deleteDoc(last.ref));
  const second = await getDocs(query(base, ...order, startAfter(date, path), limit(2))).catch(error => {
    throw new Error('Chronological cursor page failed', { cause: error });
  });
  assert.equal(second.docs[0]?.ref.path, paths[2]);
  assert.ok(second.docs.every(item => !first.docs.some(prior => prior.ref.path === item.ref.path)));
  const legacyPaths = [];
  let legacyCursor;
  do {
    const page = await getDocs(query(base, orderBy(documentId(), 'asc'),
      ...(legacyCursor ? [startAfter(legacyCursor)] : []), limit(10)));
    legacyPaths.push(...page.docs.map(item => item.ref.path));
    legacyCursor = page.size === 10 ? page.docs.at(-1).ref.path : undefined;
  } while (legacyCursor);
  assert.ok(legacyPaths.includes('orders/page-legacy'));
  assert.equal(new Set(legacyPaths).size, legacyPaths.length);
});
