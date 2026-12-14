const assert = require('node:assert/strict');
const { once } = require('node:events');
const http = require('node:http');
const { createRequire } = require('node:module');
const path = require('node:path');
const test = require('node:test');
const { setTimeout: delay } = require('node:timers/promises');
const { pathToFileURL } = require('node:url');
const { gzipSync } = require('node:zlib');

for (const backend of ['server', 'functions']) {
  const backendRequire = createRequire(path.resolve(__dirname, '..', backend, 'package.json'));
  const qs = backendRequire('qs');
  const proxyaddr = backendRequire('proxy-addr');

  const parsers = [backendRequire('body-parser')];
  if (backend === 'functions') {
    const functionsRequire = createRequire(backendRequire.resolve('firebase-functions'));
    parsers.push(functionsRequire('body-parser'));
  }
  for (const [index, parser] of parsers.entries()) {
    test(`${backend}: body-parser copy ${index + 1} survives compressed trailing bytes`, async (t) => {
      // GHSA-27r3-jxmh-p828: decoding can finish before the HTTP body does.
      const parse = parser.json();
      const server = http.createServer((req, res) => {
        parse(req, res, (error) => {
          res.statusCode = error ? 400 : 200;
          res.end(JSON.stringify(req.body));
        });
      }).listen(0, '127.0.0.1');
      t.after(() => new Promise((resolve) => server.close(resolve)));
      await once(server, 'listening');
      const body = Buffer.concat([gzipSync('{"ok":true}'), Buffer.from([0]), Buffer.alloc(100 * 1024, 'X')]);
      const response = await new Promise((resolve, reject) => {
        const request = http.request({
          host: '127.0.0.1', port: server.address().port, method: 'POST', agent: false,
          headers: { 'Content-Type': 'application/json', 'Content-Encoding': 'gzip', 'Content-Length': body.length },
        }, resolve);
        request.on('error', reject);
        request.setTimeout(3000, () => request.destroy(new Error('Compressed request timed out')));
        request.end(body);
      });
      let result = '';
      for await (const chunk of response) result += chunk;
      assert.equal(response.statusCode, 200);
      assert.deepEqual(JSON.parse(result), { ok: true });
      // Late decoder errors must not crash the worker after it responds.
      await delay(100);
    });
  }

  test(`${backend}: qs handles comma arrays containing a shadowed toString`, () => {
    for (const encodeValuesOnly of [false, true]) {
      assert.doesNotThrow(() => qs.stringify({ a: [{ toString: 'x' }] }, {
        arrayFormat: 'comma', encodeValuesOnly,
      }));
    }
  });

  test(`${backend}: proxy-addr rejects spoofed forwarding through IPv6 trust subnets`, () => {
    const req = {
      socket: { remoteAddress: '203.0.113.9' },
      headers: { 'x-forwarded-for': '10.1.2.3' },
    };
    for (const subnet of ['::ffff:10.0.0.0/8', '::/1']) {
      const trust = proxyaddr.compile(subnet);
      assert.equal(trust(req.socket.remoteAddress), false);
      assert.equal(proxyaddr(req, trust), req.socket.remoteAddress);
    }
    for (const subnet of ['10.0.0.0/8', '::ffff:10.0.0.0/104']) {
      const trust = proxyaddr.compile(subnet);
      assert.equal(trust('10.1.2.3'), true);
      assert.equal(trust('203.0.113.9'), false);
      assert.equal(proxyaddr({ ...req, socket: { remoteAddress: '10.2.3.4' } }, trust), '10.1.2.3');
    }
  });

  test(`${backend}: qs rejects bracket-key comma arrays exceeding the limit`, () => {
    assert.throws(() => qs.parse('a[]=1,2,3,4', {
      comma: true, arrayLimit: 3, throwOnLimitExceeded: true,
    }), RangeError);
  });

  test(`${backend}: qs safely serializes attacker-controlled constructor keys`, () => {
    const parsed = qs.parse('x[constructor][isBuffer]=y', { plainObjects: true });
    assert.equal(qs.stringify(parsed), 'x%5Bconstructor%5D%5BisBuffer%5D=y');
  });

  test(`${backend}: qs handles null and undefined comma-array entries`, () => {
    for (const empty of [null, undefined]) {
      assert.equal(qs.stringify({ a: [empty, 'b'] }, {
        arrayFormat: 'comma', encodeValuesOnly: true,
      }), 'a=,b');
    }
  });

  test(`${backend}: Gaxios loads and any UUID dependencies enforce buffer bounds`, () => {
    const lock = backendRequire('./package-lock.json');
    const copies = Object.keys(lock.packages).filter((key) => key.endsWith('/node_modules/gaxios') || key === 'node_modules/gaxios');
    assert.ok(copies.length > 0, 'Expected Gaxios in the dependency tree');
    for (const key of copies) {
      const manifestPath = path.resolve(__dirname, '..', backend, key, 'package.json');
      const manifest = require(manifestPath);
      assert.equal(manifest.name, 'gaxios');
      if (!manifest.dependencies?.uuid) continue;
      const uuid = createRequire(manifestPath)('uuid');
      assert.ok(uuid.validate(uuid.v4()));
      assert.throws(() => uuid.v3('x', uuid.v3.DNS, new Uint8Array(8), 4), RangeError);
      assert.throws(() => uuid.v5('x', uuid.v5.DNS, new Uint8Array(8), 4), RangeError);
      assert.throws(() => uuid.v6({}, new Uint8Array(8), 4), RangeError);
    }
    assert.equal(typeof backendRequire('gaxios').request, 'function');
    assert.equal(typeof backendRequire('firebase-admin/auth').getAuth, 'function');
  });
}

test('Firebase v7 entrypoint loads and preserves invoice authentication and validation', async (t) => {
  const backendRequire = createRequire(path.resolve(__dirname, '../functions/package.json'));
  // Keep this test offline even when the developer has a Stripe key configured.
  const savedKey = process.env.STRIPE_SECRET_KEY;
  delete process.env.STRIPE_SECRET_KEY;
  t.after(() => {
    if (savedKey !== undefined) process.env.STRIPE_SECRET_KEY = savedKey;
  });
  const { createInvoice } = backendRequire('./index.js');
  const auth = backendRequire('firebase-admin/auth').getAuth();
  t.mock.method(auth, 'verifyIdToken', async () => ({ uid: 'test-user', email: 'test@example.invalid' }));
  t.mock.method(console, 'error', () => {});
  const server = http.createServer(createInvoice).listen(0, '127.0.0.1');
  t.after(() => new Promise((resolve) => server.close(resolve)));
  await once(server, 'listening');
  const url = `http://127.0.0.1:${server.address().port}/`;
  const unauthorized = await fetch(url, { method: 'POST' });
  assert.equal(unauthorized.status, 401);
  assert.equal((await unauthorized.json()).error, 'Missing authorization token.');
  for (const [payload, status, error] of [
    [{ name: 'Test', amountCents: 1, provider: 'stripe' }, 400, 'Unsupported payment amount.'],
    [{ name: 'Test', amountCents: 120000, provider: 'linepay' }, 400, 'Unsupported payment provider.'],
    [{ name: 'Test', amountCents: 120000, provider: 'stripe', currency: 'usd' }, 400, 'Unsupported payment currency.'],
    [{ name: 'Test', amountCents: 120000, provider: 'stripe' }, 503, 'Invoice checkout is disabled; use hosted Payment Links.'],
  ]) {
    const response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: 'Bearer test-only' },
      body: JSON.stringify(payload),
    });
    assert.equal(response.status, status);
    assert.equal((await response.json()).error, error);
  }
});

test('standalone server preserves health, preflight and Firebase authentication', async (t) => {
  const backendRequire = createRequire(path.resolve(__dirname, '../server/package.json'));
  const savedInsecure = process.env.ALLOW_INSECURE_LOCAL;
  const savedExperimental = process.env.WARMEMO_ENABLE_EXPERIMENTAL_LINEPAY;
  delete process.env.ALLOW_INSECURE_LOCAL;
  delete process.env.WARMEMO_ENABLE_EXPERIMENTAL_LINEPAY;
  t.after(() => {
    if (savedInsecure !== undefined) process.env.ALLOW_INSECURE_LOCAL = savedInsecure;
    if (savedExperimental !== undefined) process.env.WARMEMO_ENABLE_EXPERIMENTAL_LINEPAY = savedExperimental;
  });
  // Capture the existing entrypoint's listener on an ephemeral port.
  const originalListen = http.Server.prototype.listen;
  let server;
  t.mock.method(http.Server.prototype, 'listen', function (...args) {
    server = this;
    args[0] = 0;
    return Reflect.apply(originalListen, this, args);
  });
  await import(pathToFileURL(path.resolve(__dirname, '../server/src/index.js')).href);
  t.after(() => new Promise((resolve) => server.close(resolve)));
  if (!server.listening) await once(server, 'listening');
  const auth = backendRequire('firebase-admin/auth').getAuth();
  const verify = t.mock.method(auth, 'verifyIdToken', async (token) => {
    if (token !== 'test-valid') throw new Error('Test invalid token');
    return { uid: 'test-user' };
  });
  const url = `http://127.0.0.1:${server.address().port}`;
  const health = await fetch(`${url}/health`);
  assert.equal(health.status, 200);
  assert.equal((await health.json()).ok, true);
  const route = `${url}/api/payments/line/request`;
  for (const preflightPath of ['/', '/api/payments/line/request', '/unregistered/path']) {
    const preflight = await fetch(`${url}${preflightPath}`, {
      method: 'OPTIONS',
      headers: {
        Origin: 'https://example.test',
        'Access-Control-Request-Method': 'POST',
        'Access-Control-Request-Headers': 'authorization,content-type',
      },
    });
    assert.equal(preflight.status, 204);
    assert.equal(preflight.headers.get('access-control-allow-origin'), 'https://example.test');
    assert.equal(preflight.headers.get('access-control-allow-credentials'), 'true');
    assert.match(preflight.headers.get('access-control-allow-methods') ?? '', /\bPOST\b/);
    assert.match(preflight.headers.get('access-control-allow-headers') ?? '', /\bauthorization\b/i);
  }
  for (const [token, status, error] of [
    [null, 401, 'Missing authorization token.'],
    ['test-invalid', 401, 'Invalid authorization token.'],
    ['test-valid', 400, 'Missing amount/orderId/description.'],
  ]) {
    const response = await fetch(route, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
      body: '{}',
    });
    assert.equal(response.status, status);
    assert.equal((await response.json()).error, error);
  }
  const disabled = await fetch(route, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: 'Bearer test-valid' },
    body: JSON.stringify({ amount: 120000, orderId: 'fixture', description: 'Fixture' }),
  });
  assert.equal(disabled.status, 503);
  assert.equal((await disabled.json()).error, 'Experimental LINE Pay checkout is disabled.');
  assert.equal(verify.mock.callCount(), 3);
});
