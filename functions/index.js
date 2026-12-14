const functions = require('firebase-functions/v1');
const express = require('express');
const cors = require('cors');
const { initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');

initializeApp();

const { RequestError, validateInvoicePayload } = require('./payment_payload.cjs');

const app = express();
app.use(cors({ origin: true }));
app.use(express.json());

app.post('/', async (req, res) => {
  try {
    const identity = await _ensureAuthorized(req);
    const payload = validateInvoicePayload(req.body, identity);
    // Legacy amount-only invoice requests cannot distinguish the two 150,000
    // plans or bind a payment to an authoritative order. Keep this route closed.
    void payload;
    return res.status(503).json({ error: 'Invoice checkout is disabled; use hosted Payment Links.' });
  } catch (err) {
    if (err instanceof RequestError) {
      return res.status(err.statusCode).json({ error: err.message });
    }
    return res.status(401).json({ error: 'Invalid authorization token.' });
  }
});

exports.createInvoice = functions
  .region('asia-east1')
  .https.onRequest(app);

async function _ensureAuthorized(req) {
  const authHeader = req.headers.authorization;
  if (!authHeader?.startsWith('Bearer ')) {
    throw new RequestError('Missing authorization token.', 401);
  }
  const token = authHeader.substring('Bearer '.length);
  return getAuth().verifyIdToken(token);
}
