import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const dependencies = resolve('tooling/emulator/node_modules');
const cli = resolve(dependencies, 'firebase-tools/lib/bin/firebase.js');
// Avoid both inherited credential variables and cached CLI user credentials.
const home = mkdtempSync(join(tmpdir(), 'warmmemo-emulator-'));
try {
  const env = {
    PATH: process.env.PATH,
    HOME: home,
    USERPROFILE: home,
    XDG_CONFIG_HOME: home,
    XDG_CACHE_HOME: home,
    JAVA_HOME: process.env.JAVA_HOME,
    SystemRoot: process.env.SystemRoot,
    CI: 'true',
    NODE_PATH: dependencies,
    WARMMEMO_RULES_EMULATOR_PORT: '18883',
    GCLOUD_PROJECT: 'demo-warmmemo-rules',
  };
  for (const key of Object.keys(env)) if (env[key] === undefined) delete env[key];
  const result = spawnSync(process.execPath, [
    cli, 'emulators:exec', '--only', 'firestore', '--project', 'demo-warmmemo-rules',
    '--config', 'firebase.rules-test.json', 'node --test tools/verify_firestore_rules.cjs',
  ], { env, stdio: 'inherit', timeout: 600_000 });
  if (result.error || result.status !== 0) {
    console.error('Demo emulator verification failed:', result.error?.message ?? result.status);
    process.exitCode = 1;
  }
} finally {
  rmSync(home, { recursive: true, force: true });
}
