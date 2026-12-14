// @ts-check

const plans = new Map([
  [120000, { code: 'city', description: 'WarmMemo - 城市極簡告別' }],
  [150000, { code: 'nature', description: 'WarmMemo - 自然環保告別' }],
  [220000, { code: 'family', description: 'WarmMemo - 家庭溫馨告別' }],
]);

class RequestError extends Error {
  /** @param {string} message @param {number} [statusCode] */
  constructor(message, statusCode = 400) {
    super(message);
    this.statusCode = statusCode;
  }
}

/** @param {unknown} value @returns {Record<string, unknown>} */
function object(value) {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    throw new RequestError('Invalid request payload.');
  }
  return /** @type {Record<string, unknown>} */ (value);
}

/** @param {unknown} body @param {unknown} identity */
function validateInvoicePayload(body, identity) {
  const input = object(body);
  for (const key of ['name', 'amountCents', 'provider']) {
    if (input[key] == null) throw new RequestError(`Missing ${key} in request payload.`);
  }
  const { name, amountCents, provider } = input;
  const currency = input.currency ?? 'twd';
  if (typeof amountCents !== 'number' || !Number.isSafeInteger(amountCents)) {
    throw new RequestError('Unsupported payment amount.');
  }
  const plan = plans.get(amountCents);
  if (!plan) throw new RequestError('Unsupported payment amount.');
  if (typeof provider !== 'string' || provider.toLowerCase() !== 'stripe') {
    throw new RequestError('Unsupported payment provider.');
  }
  if (typeof currency !== 'string' || currency.toLowerCase() !== 'twd') {
    throw new RequestError('Unsupported payment currency.');
  }
  if (typeof name !== 'string' || !name.trim() || name.length > 120) {
    throw new RequestError('Invalid customer name.');
  }
  const user = object(identity);
  if (typeof user.email !== 'string' || !user.email.trim()) {
    throw new RequestError('Authenticated account has no email address.');
  }
  if (typeof user.uid !== 'string' || !user.uid) {
    throw new RequestError('Invalid authenticated identity.', 401);
  }
  return {
    email: user.email,
    name: name.trim(),
    amountCents,
    description: plan.description,
    planCode: plan.code,
    firebaseUid: user.uid,
    currency: 'twd',
    provider: 'stripe',
  };
}

module.exports = { RequestError, validateInvoicePayload };
