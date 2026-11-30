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
  // `claude -p "/usage"` text (now = Mon 2026-11-30 18:00 Beijing)
  [["parseusage", "Current session: 34% used · resets Dec 1 at 12:40am (Asia/Shanghai)\nCurrent week (all models): 20% used · resets Dec 2 at 12pm (Asia/Shanghai)\n\nLast 24h ...\nCurrent week (Opus): 3% used · resets Dec 2 at 12pm", now],
    '{"five_hour":{"utilization":34,"resets_at":"2026-11-30T16:40:00.000Z"},"seven_day":{"utilization":20,"resets_at":"2026-12-02T04:00:00.000Z"}}'],
  [["parseusage", "Current session: 5% used · resets 9pm (Asia/Shanghai)", now], '{"five_hour":{"utilization":5,"resets_at":"2026-11-30T13:00:00.000Z"},"seven_day":null}'],
  [["parseusage", "Current session: 5% used · resets 3pm", now], '{"five_hour":{"utilization":5,"resets_at":"2026-12-01T07:00:00.000Z"},"seven_day":null}'],
  [["parseusage", "Current week: 99% used · resets Jan 3 at 9am", now], '{"five_hour":null,"seven_day":{"utilization":99,"resets_at":"2027-01-03T01:00:00.000Z"}}'],
  [["parseusage", "Current session: 12% used", now], '{"five_hour":{"utilization":12,"resets_at":null},"seven_day":null}'],
  [["parseusage", "Not logged in · Please run /login", now], ""],
  // a window whose reset time has passed shows 0%
  [["format", JSON.stringify({ five_hour: { utilization: 90, resets_at: "2026-11-30T09:00:00Z" }, seven_day: { utilization: 40, resets_at: "2026-12-03T01:00:00Z" } }), "short", now], "🟢 5h 0% · 周 40%"],
  [["statusline", JSON.stringify({ model: {}, rate_limits: { five_hour: { used_percentage: 23.5, resets_at: 1796036400 }, seven_day: { used_percentage: 41.2, resets_at: 1796263200 } } })],
    '{"five_hour":{"utilization":23.5,"resets_at":"2026-11-30T11:00:00.000Z"},"seven_day":{"utilization":41.2,"resets_at":"2026-12-03T02:00:00.000Z"}}'],
  [["statusline", JSON.stringify({ rate_limits: { seven_day: { used_percentage: 5 } } })], '{"five_hour":null,"seven_day":{"utilization":5,"resets_at":null}}'],
  [["statusline", JSON.stringify({ model: {} })], ""],
  [["statusline", "garbage"], ""],
  [["getstatus", JSON.stringify({ statusLine: { type: "command", command: "~/x.sh" } })], "~/x.sh"],
  [["getstatus", ""], ""],
  [["getstatus", "{bad"], ""],
  [["setstatus", "", "/a/statusline.sh"], JSON.stringify({ statusLine: { type: "command", command: "/a/statusline.sh" } }, null, 2)],
  [["setstatus", JSON.stringify({ model: "opus", statusLine: { type: "command", command: "old", padding: 2 } }), "/a/s.sh"],
    JSON.stringify({ model: "opus", statusLine: { type: "command", command: "/a/s.sh", padding: 2 } }, null, 2)],
  [["setstatus", "{bad", "/a/s.sh"], ""],
  [["unsetstatus", JSON.stringify({ model: "opus", statusLine: { command: "x" } })], JSON.stringify({ model: "opus" }, null, 2)],
];

let failed = 0;
for (const [args, want] of cases) {
  const got = run(args.map(String));
  try { assert.strictEqual(got, want); console.log("ok  ", args[0], "->", String(got).slice(0, 60)); }
  catch { failed++; console.log("FAIL", args[0], "got", JSON.stringify(got), "want", JSON.stringify(want)); }
}
const j = JSON.parse(run(["format", usage, "json", String(now)]));
assert.strictEqual(j.five_hour.percent, 42);
console.log(failed ? `${failed} failed` : "all passed");
process.exit(failed ? 1 : 0);
