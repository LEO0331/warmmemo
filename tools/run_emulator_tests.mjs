import { spawnSync } from 'node:child_process';
import { resolve } from 'node:path';

const dependencies = resolve('tooling/emulator/node_modules');
const cli = resolve(dependencies, 'firebase-tools/lib/bin/firebase.js');
// Never inherit deployment credentials or select a real Firebase project.
const env = {
  PATH: process.env.PATH,
  HOME: process.env.HOME,
  JAVA_HOME: process.env.JAVA_HOME,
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
if (result.error || result.status !== 0) process.exitCode = 1;
