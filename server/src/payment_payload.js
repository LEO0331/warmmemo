// @ts-check

const allowedAmounts = new Set([120000, 150000, 220000]);

/**
 * @typedef {{ok: true, amount: number, currency: 'TWD', orderId: string, description: string}
 * | {ok: false, error: string}} LinePayPayload
 */

/** @param {unknown} body @returns {LinePayPayload} */
export function validateLinePayPayload(body) {
  if (typeof body !== 'object' || body === null || Array.isArray(body)) {
    return { ok: false, error: 'Missing amount/orderId/description.' };
  }
  const input = /** @type {Record<string, unknown>} */ (body);
  const { amount, orderId, description } = input;
  const currency = input.currency ?? 'TWD';
  if (amount == null || orderId == null || description == null) {
    return { ok: false, error: 'Missing amount/orderId/description.' };
  }
  if (typeof amount !== 'number' || !Number.isSafeInteger(amount) || amount <= 0) {
    return { ok: false, error: 'Invalid amount.' };
  }
  if (!allowedAmounts.has(amount)) return { ok: false, error: 'Amount not allowed.' };
  if (typeof currency !== 'string' || currency.toUpperCase() !== 'TWD') {
    return { ok: false, error: 'Unsupported payment currency.' };
  }
  if (typeof orderId !== 'string' || !/^[A-Za-z0-9_-]{1,200}$/.test(orderId)) {
    return { ok: false, error: 'Invalid order ID.' };
  }
  if (typeof description !== 'string' || !description.trim() || description.length > 80) {
    return { ok: false, error: 'Invalid description.' };
  }
  return { ok: true, amount, currency: 'TWD', orderId, description };
}

/** @param {string | undefined} nodeEnv @param {string | undefined} flag */
export function experimentalLinePayEnabled(nodeEnv, flag) {
  return nodeEnv !== 'production' && flag === 'true';
}
