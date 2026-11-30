// Parsing and formatting helpers for claude-usage-bar.
// Usage data shape (same as Claude's own usage endpoints):
//   {"five_hour":{"utilization":0..100,"resets_at":ISO},"seven_day":{...}}
// Runs on macOS via `osascript -l JavaScript lib/usage.js <cmd> ...` (JXA, no extra
// dependencies), and under Node for tests (see test/run.js).
//
// Commands:
//   format     <usage-json> <style> <now-ms>  -> one line for the Touch Bar
//              style: short | long | 5h | 7d | json
//   statusline <claude-code-statusline-json>   -> usage JSON, or "" if no rate_limits
//   getstatus  <settings-json>                 -> current statusLine command, or ""
//   setstatus  <settings-json> <command>       -> settings JSON with statusLine set

function pct(period) {
  if (!period || typeof period.utilization !== "number") return null;
  return Math.round(period.utilization);
}

function dot(p) {
  if (p === null) return "⚪";
  if (p >= 90) return "🔴";
  if (p >= 70) return "🟡";
  return "🟢";
}

function pad2(n) {
  return (n < 10 ? "0" : "") + n;
}

var WEEKDAYS = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"];

// "14:30" if the reset is within 24h, otherwise "周四 14:30".
function resetLabel(period, nowMs) {
  if (!period || !period.resets_at) return "";
  var t = new Date(period.resets_at);
  if (isNaN(t.getTime())) return "";
  var hm = pad2(t.getHours()) + ":" + pad2(t.getMinutes());
  if (t.getTime() - nowMs < 24 * 3600 * 1000) return hm;
  return WEEKDAYS[t.getDay()] + " " + hm;
}

function show(p) {
  return p === null ? "--" : p + "%";
}

function formatUsage(usageText, style, nowMs) {
  var u;
  try {
    u = JSON.parse(usageText);
  } catch (e) {
    return "Claude ⚠️ 数据解析失败";
  }
  if (u && u.error) return "Claude ⚠️ " + (u.error.message || u.error.type || "接口报错");
  // A window whose reset time has passed has started over: show 0%.
  function cur(p) {
    if (p && p.resets_at && new Date(p.resets_at).getTime() <= nowMs) return { utilization: 0, resets_at: null };
    return p;
  }
  u.five_hour = cur(u.five_hour);
  u.seven_day = cur(u.seven_day);
  var h5 = pct(u.five_hour);
  var d7 = pct(u.seven_day);
  var r5 = resetLabel(u.five_hour, nowMs);
  var r7 = resetLabel(u.seven_day, nowMs);

  switch (style) {
    case "5h":
      return dot(h5) + " 5h " + show(h5) + (r5 ? " ↻" + r5 : "");
    case "7d":
      return dot(d7) + " 7d " + show(d7) + (r7 ? " ↻" + r7 : "");
    case "long":
      return (
        dot(h5) + " 5h " + show(h5) + (r5 ? " ↻" + r5 : "") +
        "  " +
        dot(d7) + " 周 " + show(d7) + (r7 ? " ↻" + r7 : "")
      );
    case "json":
      return JSON.stringify({
        five_hour: { percent: h5, resets: r5 },
        seven_day: { percent: d7, resets: r7 },
      });
    default:
      return dot(Math.max(h5 || 0, d7 || 0)) + " 5h " + show(h5) + " · 周 " + show(d7);
  }
}

// Claude Code's status line input carries
//   rate_limits: {five_hour: {used_percentage: 0..100, resets_at: epoch-seconds}, seven_day: {...}}
function fromStatusline(text) {
  var j;
  try { j = JSON.parse(text); } catch (e) { return ""; }
  var rl = j && j.rate_limits;
  if (!rl) return "";
  function win(w) {
    if (!w || typeof w.used_percentage !== "number") return null;
    return {
      utilization: w.used_percentage,
      resets_at: w.resets_at ? new Date(w.resets_at * 1000).toISOString() : null,
    };
  }
  var out = { five_hour: win(rl.five_hour), seven_day: win(rl.seven_day) };
  if (!out.five_hour && !out.seven_day) return "";
  return JSON.stringify(out);
}

function parseSettings(text) {
  if (!String(text || "").trim()) return {};
  return JSON.parse(text);
}

function getStatus(text) {
  try {
    var sl = parseSettings(text).statusLine;
    return (sl && sl.command) || "";
  } catch (e) {
    return "";
  }
}

function setStatus(text, command) {
  var j;
  try { j = parseSettings(text); } catch (e) { return ""; }
  var sl = j.statusLine && typeof j.statusLine === "object" ? j.statusLine : {};
  sl.type = "command";
  sl.command = command;
  j.statusLine = sl;
  return JSON.stringify(j, null, 2);
}

function unsetStatus(text) {
  var j;
  try { j = parseSettings(text); } catch (e) { return text; }
  delete j.statusLine;
  return JSON.stringify(j, null, 2);
}

function run(argv) {
  var cmd = argv[0];
  if (cmd === "format") return formatUsage(argv[1] || "", argv[2] || "short", Number(argv[3]) || Date.now());
  if (cmd === "statusline") return fromStatusline(argv[1] || "");
  if (cmd === "getstatus") return getStatus(argv[1] || "");
  if (cmd === "setstatus") return setStatus(argv[1] || "", argv[2] || "");
  if (cmd === "unsetstatus") return unsetStatus(argv[1] || "");
  return "usage: format|statusline|getstatus|setstatus ...";
}

if (typeof module !== "undefined") {
  module.exports = { run: run, formatUsage: formatUsage, fromStatusline: fromStatusline, getStatus: getStatus, setStatus: setStatus };
}
