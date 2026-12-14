import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const keys = ['STRIPE_PAYMENT_LINK_120000', 'STRIPE_PAYMENT_LINK_150000', 'STRIPE_PAYMENT_LINK_220000'];
const historical = ['WARMEMO_USE_HOSTED_PAYMENT_LINKS', 'WARMEMO_PAYMENT_BACKEND_URL', 'WARMEMO_PAYMENT_FUNCTION'];
const shaPattern = /^[a-f0-9]{40}$/;
const digest = data => createHash('sha256').update(data).digest('hex');

export function paymentConfig(raw) {
  let input;
  try { input = JSON.parse(raw || '{}'); } catch { throw new Error('Invalid payment JSON'); }
  if (!input || typeof input !== 'object' || Array.isArray(input) ||
      Object.keys(input).some(key => !keys.includes(key) && !historical.includes(key))) {
    throw new Error('Payment configuration contains unsupported fields');
  }
  const output = {};
  for (const key of keys) {
    if (input[key] === undefined || input[key] === '') continue;
    const value = input[key];
    if (typeof value !== 'string' || !/^https:\/\/buy\.stripe\.com\/[A-Za-z0-9_/-]+(?:\?[^\s#]*)?$/.test(value)) {
      throw new Error('Invalid hosted Stripe link configuration');
    }
    const url = new URL(value);
    if (url.origin !== 'https://buy.stripe.com' || url.username || url.password ||
        url.hash || url.pathname === '/') throw new Error('Invalid hosted Stripe link configuration');
    output[key] = value;
  }
  if (Object.keys(output).length !== 0 && Object.keys(output).length !== keys.length) {
    throw new Error('Configure all three hosted links or none');
  }
  return output;
}

export function verifyBuild(root) {
  const html = readFileSync(join(root, 'index.html'), 'utf8');
  if (!/<base href="\/warmmemo\/">/.test(html) || !html.includes('flutter_bootstrap.js')) {
    throw new Error('Incorrect Pages base path or bootstrap');
  }
  if (readFileSync(join(root, '404.html'), 'utf8') !== html) {
    throw new Error('SPA fallback differs from index.html');
  }
  for (const path of ['.nojekyll', 'robots.txt', 'sitemap.xml', 'flutter_bootstrap.js', 'main.dart.js']) {
    const stat = statSync(join(root, path));
    if (!stat.isFile() || (path !== '.nojekyll' && stat.size === 0)) throw new Error('Missing build output: ' + path);
  }
  return digest(readFileSync(join(root, 'main.dart.js')));
}

export function releaseManifest(root, sha) {
  if (!shaPattern.test(sha)) throw new Error('Invalid release revision');
  return { schemaVersion: 1, commit: sha, mainJsSha256: verifyBuild(root) };
}

export function verifySdk(version, expected) {
  if (version?.frameworkVersion !== expected.trim()) throw new Error('Unexpected Flutter SDK');
}

async function smoke(sha, expectedDigest) {
  if (!shaPattern.test(sha) || !/^[a-f0-9]{64}$/.test(expectedDigest ?? '')) throw new Error('Invalid release provenance');
  const origin = 'https://leo0331.github.io/warmmemo/';
  for (let attempt = 0; attempt < 8; attempt++) {
    try {
      const get = async path => {
        const res = await fetch(origin + path + '?release=' + sha, { cache: 'no-store', redirect: 'error', signal: AbortSignal.timeout(15000) });
        if (!res.ok) throw new Error('HTTP failure');
        return res;
      };
      const manifest = await (await get('release-manifest.json')).json();
      if (manifest.schemaVersion !== 1 || manifest.commit !== sha ||
          manifest.mainJsSha256 !== expectedDigest) throw new Error('Release not visible');
      const html = await (await get('index.html')).text();
      if (!html.includes('<base href="/warmmemo/">') || !html.includes('flutter_bootstrap.js')) throw new Error('Unexpected index');
      const js = Buffer.from(await (await get('main.dart.js')).arrayBuffer());
      if (digest(js) !== manifest.mainJsSha256) throw new Error('Release digest mismatch');
      console.log('Public static release verified for ' + sha);
      return;
    } catch {
      if (attempt === 7) throw new Error('Published release could not be verified');
      await new Promise(resolve => setTimeout(resolve, 10000));
    }
  }
}

async function main() {
  const [command, path, sha] = process.argv.slice(2);
  if (command === 'config') {
    const config = paymentConfig(process.env.PAYMENT_CONFIG_JSON);
    writeFileSync(path, JSON.stringify(config), { mode: 0o600, flag: 'wx' });
    console.log('Validated public hosted payment configuration: ' + Object.keys(config).length + ' links');
  } else if (command === 'verify') {
    verifyBuild(path);
    console.log('Static web artifact verified');
  } else if (command === 'manifest') {
    writeFileSync(join(path, 'release-manifest.json'), JSON.stringify(releaseManifest(path, sha)) + '\n');
  } else if (command === 'sdk') {
    verifySdk(JSON.parse(readFileSync(0, 'utf8')), readFileSync('.flutter-version', 'utf8'));
  } else if (command === 'smoke') {
    await smoke(path, sha);
  } else {
    throw new Error('Unknown release policy command');
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  await main().catch(error => { console.error(error.message); process.exitCode = 1; });
}
