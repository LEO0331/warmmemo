import { appendFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const lanes = ["analyze_and_test", "firestore_rules", "web_build", "dependency_security"];

export function evaluateQuality(results) {
  if (!results || typeof results !== "object" || Array.isArray(results)) throw new Error("Invalid quality gate result");
  const rows = lanes.map(name => [name, results[name]?.result ?? "missing"]);
  const passed = Object.keys(results).length === lanes.length && rows.every(([, result]) => result === "success");
  return { passed, rows };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const { passed, rows } = evaluateQuality(JSON.parse(process.env.RESULTS ?? "{}"));
  const summary = ["## Quality gate", "", "| Lane | Result |", "| --- | --- |", ...rows.map(([name, result]) => `| ${name} | ${result} |`)].join("\n") + "\n";
  console.log(summary);
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, summary);
  if (!passed) process.exitCode = 1;
}
