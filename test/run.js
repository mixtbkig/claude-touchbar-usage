// Node tests for lib/usage.js (the same file runs as JXA on macOS).
const assert = require("assert");
const { run } = require("../lib/usage.js");

process.env.TZ = "Asia/Shanghai";
const now = Date.parse("2026-11-30T10:00:00Z"); // 18:00 Beijing, Monday
const usage = JSON.stringify({
  five_hour: { utilization: 42.4, resets_at: "2026-11-30T12:30:00Z" },
  seven_day: { utilization: 77.6, resets_at: "2026-12-03T01:00:00+00:00" },
  seven_day_opus: null,
  extra_usage: { is_enabled: false },
});

const cases = [
  [["format", usage, "short", now], "🟡 5h 42% · 周 78%"],
  [["format", usage, "5h", now], "🟢 5h 42% ↻20:30"],
  [["format", usage, "7d", now], "🟡 7d 78% ↻周四 09:00"],
  [["format", usage, "long", now], "🟢 5h 42% ↻20:30  🟡 周 78% ↻周四 09:00"],
  [["format", JSON.stringify({ five_hour: { utilization: 95 }, seven_day: null }), "short", now], "🔴 5h 95% · 周 --"],
  [["format", "not json", "short", now], "Claude ⚠️ 数据解析失败"],
  [["format", JSON.stringify({ type: "error", error: { type: "authentication_error", message: "bad" } }), "short", now], "Claude ⚠️ bad"],
  [["token", JSON.stringify({ claudeAiOauth: { accessToken: "sk-ant-oat01-x", expiresAt: now + 1000 } }), now], "sk-ant-oat01-x"],
  [["token", JSON.stringify({ claudeAiOauth: { accessToken: "sk-ant-oat01-x", expiresAt: now - 1 } }), now], "EXPIRED"],
  [["token", "", now], "NOTFOUND"],
  [["token", "{}", now], "NOTFOUND"],
];

let failed = 0;
for (const [args, want] of cases) {
  const got = run(args.map(String));
  try { assert.strictEqual(got, want); console.log("ok  ", args[0], args[2], "->", got); }
  catch { failed++; console.log("FAIL", args[0], args[2], "got", JSON.stringify(got), "want", JSON.stringify(want)); }
}
const j = JSON.parse(run(["format", usage, "json", String(now)]));
assert.strictEqual(j.five_hour.percent, 42);
console.log(failed ? `${failed} failed` : "all passed");
process.exit(failed ? 1 : 0);
