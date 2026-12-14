import assert from 'node:assert/strict';
import test from 'node:test';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { paymentConfig, releaseManifest, verifyBuild, verifySdk } from './release-policy.mjs';

test('only public hosted links are forwarded to the web compiler', () => {
  const good = Object.fromEntries([120000, 150000, 220000].map(n => ['STRIPE_PAYMENT_LINK_' + n, 'https://buy.stripe.com/fixture' + n]));
  assert.deepEqual(paymentConfig(JSON.stringify({ ...good, WARMEMO_PAYMENT_BACKEND_URL: 'ignored' })), good);
  assert.deepEqual(paymentConfig(''), {});
  for (const invalid of [
    '{bad', 'null', '[]', '{"STRIPE_SECRET_KEY":"synthetic"}',
    JSON.stringify({ STRIPE_PAYMENT_LINK_120000: good.STRIPE_PAYMENT_LINK_120000 }),
    JSON.stringify({ ...good, STRIPE_PAYMENT_LINK_120000: 'https://buy.stripe.com.evil.invalid/x' }),
    JSON.stringify({ ...good, STRIPE_PAYMENT_LINK_120000: 'https://buy.stripe.com@evil.invalid/x' }),
  ]) assert.throws(() => paymentConfig(invalid));
});

test('release manifest binds the exact revision and bundle bytes', () => {
  const root = mkdtempSync(join(tmpdir(), 'warmmemo-release-test-'));
  try {
    const html = '<base href="/warmmemo/"><script src="flutter_bootstrap.js"></script>';
    for (const name of ['index.html', '404.html']) writeFileSync(join(root, name), html);
    for (const name of ['robots.txt', 'sitemap.xml', 'flutter_bootstrap.js', 'main.dart.js']) writeFileSync(join(root, name), 'fixture');
    writeFileSync(join(root, '.nojekyll'), '');
    const first = releaseManifest(root, 'a'.repeat(40));
    assert.equal(first.commit, 'a'.repeat(40));
    assert.equal(first.mainJsSha256, verifyBuild(root));
    writeFileSync(join(root, 'main.dart.js'), 'new fixture');
    assert.notEqual(first.mainJsSha256, verifyBuild(root));
    assert.throws(() => releaseManifest(root, 'main'));
    writeFileSync(join(root, '404.html'), 'wrong');
    assert.throws(() => verifyBuild(root));
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test('SDK version must equal the recorded pin', () => {
  verifySdk({ frameworkVersion: '3.47.2' }, '3.47.2\n');
  assert.throws(() => verifySdk({ frameworkVersion: '3.50.0' }, '3.47.2'));
});
