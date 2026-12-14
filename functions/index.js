const functions = require('firebase-functions/v1');
const express = require('express');
const cors = require('cors');
const { initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');

initializeApp();

const stripePlans = new Map([
  [120000, { code: 'city', description: 'WarmMemo - 城市極簡告別' }],
  [150000, { code: 'nature', description: 'WarmMemo - 自然環保告別' }],
  [220000, { code: 'family', description: 'WarmMemo - 家庭溫馨告別' }],
]);

const app = express();
app.use(cors({ origin: true }));
app.use(express.json());

app.post('/', async (req, res) => {
  try {
    const identity = await _ensureAuthorized(req);
    const payload = _validatePayload(req.body, identity);
    // Legacy amount-only invoice requests cannot distinguish the two 150,000
    // plans or bind a payment to an authoritative order. Keep this route closed.
    void payload;
    return res.status(503).json({ error: 'Invoice checkout is disabled; use hosted Payment Links.' });
  } catch (err) {
    console.error('createInvoice', err);
    return res.status(err.statusCode ?? 400).json({ error: err.message });
  }
});

exports.createInvoice = functions
  .region('asia-east1')
  .https.onRequest(app);

async function _ensureAuthorized(req) {
  const authHeader = req.headers.authorization;
  if (!authHeader?.startsWith('Bearer ')) {
    const error = new Error('Missing authorization token.');
    error.statusCode = 401;
    throw error;
  }
  const token = authHeader.substring('Bearer '.length);
  return getAuth().verifyIdToken(token);
}

function _validatePayload(body, identity) {
  const required = ['name', 'amountCents', 'provider'];
  for (const key of required) {
    if (body[key] == null) {
      const error = new Error(`Missing ${key} in request payload.`);
      error.statusCode = 400;
      throw error;
    }
  }
  const amountCents = Number(body.amountCents);
  const plan = stripePlans.get(amountCents);
  if (!Number.isInteger(amountCents) || !plan) {
    const error = new Error('Unsupported payment amount.');
    error.statusCode = 400;
    throw error;
  }
  const provider = String(body.provider).toLowerCase();
  if (provider !== 'stripe') {
    const error = new Error('Unsupported payment provider.');
    error.statusCode = 400;
    throw error;
  }
  const currency = String(body.currency ?? 'twd').toLowerCase();
  if (currency !== 'twd') {
    const error = new Error('Unsupported payment currency.');
    error.statusCode = 400;
    throw error;
  }
  const email = identity.email;
  if (!email) {
    const error = new Error('Authenticated account has no email address.');
    error.statusCode = 400;
    throw error;
  }
  return {
    email,
    name: String(body.name).slice(0, 120),
    amountCents,
    description: plan.description,
    planCode: plan.code,
    firebaseUid: identity.uid,
    currency,
    provider,
  };
}

