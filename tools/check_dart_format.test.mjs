import assert from 'node:assert/strict';
import test from 'node:test';
import { check, newFormattingDebt } from './check_dart_format.mjs';

test('existing formatting debt remains visible but new debt fails', () => {
  assert.deepEqual(newFormattingDebt(new Set(['lib/a.dart', 'lib/b.dart']), new Set(['lib/a.dart'])), ['lib/b.dart']);
  assert.deepEqual(newFormattingDebt(new Set(['lib/a.dart']), new Set(['lib/a.dart', 'lib/b.dart'])), []);
});

test('a broken base cannot grant a formatting exemption or block repairs', () => {
  const run = (_command, args) => {
    const paths = args.filter(value => value.endsWith('.dart'));
    if (paths.includes('lib/b.dart')) {
      return { status: 65, stdout: '', stderr: 'Could not format because the source could not be parsed:' };
    }
    return { status: 1, stdout: 'Changed lib/a.dart\n', stderr: '' };
  };
  const paths = ['lib/a.dart', 'lib/b.dart'];
  const baseline = check('/tmp', paths, { historical: true, run });
  assert.deepEqual([...baseline], ['lib/a.dart']);
  assert.deepEqual(newFormattingDebt(new Set(paths), baseline), ['lib/b.dart']);
  assert.throws(() => check('/tmp', paths, { run }), /formatter failed/);
  assert.throws(() => check('/tmp', paths, {
    historical: true, run: () => ({ status: 2, stdout: '', stderr: 'unknown failure' }),
  }), /formatter failed/);
});
