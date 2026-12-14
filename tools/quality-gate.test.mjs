import assert from "node:assert/strict";
import test from "node:test";
import { evaluateQuality } from "./quality-gate.mjs";

const good = () => Object.fromEntries(["analyze_and_test", "firestore_rules", "web_build", "dependency_security"].map(name => [name, { result: "success" }]));
test("requires all four named lanes to succeed", () => {
  assert.equal(evaluateQuality(good()).passed, true);
  for (const result of ["failure", "cancelled", "skipped", "neutral"]) {
    assert.equal(evaluateQuality({ ...good(), firestore_rules: { result } }).passed, false);
  }
  const missing = good();
  delete missing.web_build;
  assert.equal(evaluateQuality(missing).passed, false);
  assert.equal(evaluateQuality({ ...missing, unknown: { result: "success" } }).passed, false);
  assert.throws(() => evaluateQuality(null), /Invalid quality/);
});
