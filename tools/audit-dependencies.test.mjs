import assert from "node:assert/strict";
import test from "node:test";
import { advisoryKeys, regressions } from "./audit-dependencies.mjs";

function report(vulnerabilities = {}) {
  return { auditReportVersion: 2, vulnerabilities, metadata: { vulnerabilities: {} } };
}
function item(severity = "moderate", nodes = ["node_modules/example"], source = 1) {
  return { severity, nodes, via: [{ source, severity }] };
}

test("unchanged advisory debt is visible but does not block unrelated changes", () => {
  const baseline = report({ example: item() });
  assert.equal(advisoryKeys(baseline).size, 1);
  assert.deepEqual(regressions(baseline, baseline), []);
  assert.deepEqual(regressions(report(), baseline), []);
});

test("new advisories, newly affected paths and severity changes fail comparison", () => {
  const baseline = report({ example: item() });
  assert.equal(regressions(report({ example: item("high") }), baseline).length, 1);
  assert.equal(regressions(report({ example: item("moderate", ["node_modules/example", "node_modules/other/node_modules/example"]) }), baseline).length, 1);
  assert.equal(regressions(report({ example: item("moderate", ["node_modules/example"], 2) }), baseline).length, 1);
});

test("malformed or unavailable audit data fails closed", () => {
  for (const invalid of [{}, { ...report(), error: {} }, report({ example: { severity: "high" } })]) {
    assert.throws(() => advisoryKeys(invalid), /Invalid npm/);
  }
});
