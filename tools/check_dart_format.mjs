import { spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const selected = path => /^(lib|test|tools|patrol_test|integration_test)\/.*\.dart$/.test(path);
const git = (...args) => {
  const result = spawnSync('git', args, { encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });
  if (result.status !== 0 || result.error) throw new Error('git command failed: ' + args[0]);
  return result.stdout;
};

export function newFormattingDebt(current, base) {
  return [...current].filter(path => !base.has(path)).sort();
}

export function check(cwd, paths, { historical = false, run = spawnSync } = {}) {
  if (!paths.length) return new Set();
  const result = run('dart', [
    'format', '--output=none', '--set-exit-if-changed',
    '--language-version=3.11', '--summary=none', ...paths,
  ], { cwd, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
  // The candidate must always parse. A broken historical base is not a
  // formatter baseline: isolate its parse errors and require repaired files
  // to be formatted. All other process failures remain fatal.
  if (historical && !result.error && !result.signal &&
      result.status !== 0 && result.stderr.includes('Could not format because the source could not be parsed:')) {
    if (paths.length === 1) {
      console.log('Historical syntax error; no formatting exemption: ' + paths[0]);
      return new Set();
    }
    const middle = Math.floor(paths.length / 2);
    return new Set([
      ...check(cwd, paths.slice(0, middle), { historical, run }),
      ...check(cwd, paths.slice(middle), { historical, run }),
    ]);
  }
  if (result.error || result.signal || ![0, 1].includes(result.status) || result.stderr.trim()) {
    throw new Error('Dart formatter failed: ' + (result.stderr || result.error || result.status));
  }
  const changed = new Set(result.stdout.split(/\r?\n/).filter(line => line.startsWith('Changed ')).map(line => line.slice(8).replaceAll('\\', '/')));
  if ((result.status === 1) !== (changed.size > 0) || [...changed].some(path => !paths.includes(path))) {
    throw new Error('Unrecognized Dart formatter output: ' + result.stdout);
  }
  return changed;
}

function main() {
  const base = process.argv[2];
  if (!/^[a-f0-9]{40}$/.test(base ?? '')) throw new Error('Provide an exact baseline commit SHA');
  const paths = git('ls-files', '-z').split('\0').filter(selected);
  const baselinePaths = new Set(git('ls-tree', '-r', '--name-only', '-z', base).split('\0').filter(selected));
  const scratch = mkdtempSync(join(tmpdir(), 'warmmemo-format-'));
  try {
    const common = paths.filter(path => baselinePaths.has(path));
    for (const path of common) {
      const dest = join(scratch, path);
      mkdirSync(dirname(dest), { recursive: true });
      writeFileSync(dest, git('show', base + ':' + path));
    }
    const current = check(process.cwd(), paths);
    const prior = check(scratch, common, { historical: true });
    const introduced = newFormattingDebt(current, prior);
    console.log(`Dart formatting: ${current.size} files need formatting; ${introduced.length} new debt files.`);
    for (const path of current) console.log(`  ${prior.has(path) ? 'existing' : 'NEW'}: ${path}`);
    if (introduced.length) {
      // Print formatter output for new debt to support a focused corrective patch.
      const formatted = spawnSync('dart', ['format', '--output=show', '--language-version=3.11', '--summary=none', ...introduced], { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
      if (formatted.status === 0) console.log(formatted.stdout);
      process.exitCode = 1;
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) main();
