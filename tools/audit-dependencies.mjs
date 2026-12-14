import { spawnSync } from "node:child_process";
import { mkdtempSync, mkdirSync, writeFileSync, rmSync, appendFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const manifests = ["server", "functions", "tooling/static", "tooling/emulator"];
const levels = ["info", "low", "moderate", "high", "critical"];

// Include package, installed path, advisory identifiers (or transitive dependency)
// and severity. This detects new affected paths and escalations, not just totals.
export function advisoryKeys(report) {
  if (report.auditReportVersion !== 2 || report.error || !report.vulnerabilities ||
    typeof report.vulnerabilities !== "object" || Array.isArray(report.vulnerabilities) ||
    !report.metadata?.vulnerabilities) throw new Error("Invalid npm audit report");
  const keys = new Set();
  for (const [name, vulnerability] of Object.entries(report.vulnerabilities)) {
    if (!levels.includes(vulnerability.severity) || !Array.isArray(vulnerability.nodes) ||
      !vulnerability.nodes.length || !Array.isArray(vulnerability.via) || !vulnerability.via.length) {
      throw new Error("Invalid npm advisory entry");
    }
    for (const node of vulnerability.nodes) {
      for (const via of vulnerability.via) {
        const identifier = typeof via === "string" ? `dependency:${via}` : `advisory:${via.source ?? via.url}`;
        const severity = typeof via === "string" ? vulnerability.severity : (via.severity ?? vulnerability.severity);
        if (!levels.includes(severity)) throw new Error("Invalid npm advisory severity");
        keys.add(JSON.stringify([name, node, identifier, severity]));
      }
    }
  }
  return keys;
}

export function regressions(current, baseline) {
  const prior = advisoryKeys(baseline);
  return [...advisoryKeys(current)].filter(key => !prior.has(key)).sort();
}

function run(command, args, cwd) {
  const result = spawnSync(command, args, { cwd, encoding: "utf8", timeout: 120_000, maxBuffer: 16 * 1024 * 1024 });
  if (result.error) throw new Error(`${command} execution failed`);
  return result;
}

function audit(cwd) {
  const result = run("npm", ["audit", "--package-lock-only", "--ignore-scripts", "--json"], cwd);
  if (result.status !== 0 && result.status !== 1) throw new Error("npm audit did not complete");
  const report = JSON.parse(result.stdout);
  advisoryKeys(report);
  return report;
}

function readRevision(revision, path) {
  const result = run("git", ["show", `${revision}:${path}`], process.cwd());
  if (result.status !== 0) throw new Error("Unable to read baseline dependency manifests");
  return result.stdout;
}

function main() {
  const strict = process.argv.includes("--strict");
  const base = process.argv[process.argv.indexOf("--base") + 1];
  if (!strict && (!process.argv.includes("--base") || !/^[a-f0-9]{40}$/.test(base ?? ""))) {
    throw new Error("Supply --base <40-character commit SHA> or --strict");
  }
  const scratch = mkdtempSync(join(tmpdir(), "warmmemo-audit-"));
  try {
    const summary = ["## Dependency audit", "", "| Manifest | Current advisory/path entries | New entries | High/critical packages |", "| --- | ---: | ---: | ---: |"];
    let failed = false;
    for (const [index, directory] of manifests.entries()) {
      const current = audit(resolve(directory));
      const count = advisoryKeys(current).size;
      for (const [name, item] of Object.entries(current.vulnerabilities)) {
        console.log(JSON.stringify({ manifest: directory, package: name, severity: item.severity, range: item.range, fixAvailable: item.fixAvailable }));
      }
      const high = Object.values(current.vulnerabilities).filter(item => ["high", "critical"].includes(item.severity)).length;
      let introduced = [];
      if (!strict) {
        const baselineDir = join(scratch, String(index));
        mkdirSync(baselineDir);
        for (const name of ["package.json", "package-lock.json"]) {
          writeFileSync(join(baselineDir, name), readRevision(base, directory === "." ? name : `${directory}/${name}`));
        }
        introduced = regressions(current, audit(baselineDir));
        for (const key of introduced) console.error("New or changed advisory:", key);
      }
      summary.push(`| ${directory} | ${count} | ${strict ? "n/a" : introduced.length} | ${high} |`);
      if (strict ? high > 0 : introduced.length > 0) failed = true;
    }
    const output = summary.join("\n") + "\n";
    console.log(output);
    if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, output);
    if (failed) process.exitCode = 1;
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) main();
