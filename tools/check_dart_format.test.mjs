import assert from 'node:assert/strict';
import test from 'node:test';
import { newFormattingDebt } from './check_dart_format.mjs';

test('existing formatting debt remains visible but new debt fails', () => {
  assert.deepEqual(newFormattingDebt(new Set(['lib/a.dart', 'lib/b.dart']), new Set(['lib/a.dart'])), ['lib/b.dart']);
  assert.deepEqual(newFormattingDebt(new Set(['lib/a.dart']), new Set(['lib/a.dart', 'lib/b.dart'])), []);
});
