import { execFileSync } from 'node:child_process';

const paths = execFileSync('git', ['ls-files', '-z'], { encoding: 'utf8' }).split('\0').filter(path => /^(server|functions|tools)\/.*\.(?:js|cjs|mjs)$/.test(path));
for (const path of paths) execFileSync(process.execPath, ['--check', path], { stdio: 'inherit' });
console.log(`Node syntax checked ${paths.length} tracked files.`);
