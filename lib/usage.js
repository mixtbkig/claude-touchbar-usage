// Parsing and formatting helpers for claude-usage-bar.
// Runs on macOS via `osascript -l JavaScript lib/usage.js <cmd> ...` (JXA, no extra
// dependencies), and under Node for tests (see test/run.js).
//
// Commands:
//   token  <credentials-json> <now-ms>      -> "<accessToken>" | "EXPIRED" | "NOTFOUND"
//   format <usage-json> <style> <now-ms>    -> one line of text for the Touch Bar
//          style: short | long | 5h | 7d | json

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

// `security find-generic-password -w` prints the secret as hex when it contains
// non-ASCII bytes. Decode that (UTF-8) before parsing.
function unhex(s) {
  if (!/^([0-9a-fA-F]{2})+$/.test(s)) return s;
  var pct = s.replace(/(..)/g, "%$1");
  try { return decodeURIComponent(pct); } catch (e) { return s; }
}

function extractToken(credsText, nowMs) {
  var creds;
  credsText = String(credsText || "").trim();
  try {
    creds = JSON.parse(unhex(credsText));
  } catch (e) {
    return "NOTFOUND";
  }
  var o = creds && (creds.claudeAiOauth || creds);
  if (!o || !o.accessToken) return "NOTFOUND";
  if (typeof o.expiresAt === "number" && o.expiresAt <= nowMs) return "EXPIRED";
  return o.accessToken;
}

function formatUsage(usageText, style, nowMs) {
  var u;
  try {
    u = JSON.parse(usageText);
  } catch (e) {
    return "Claude ⚠️ 数据解析失败";
  }
  if (u && u.error) return "Claude ⚠️ " + (u.error.message || u.error.type || "接口报错");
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

// Convert anthropic-ratelimit-unified-* response headers (utilization 0..1,
// reset in epoch seconds) into the same shape as the /api/oauth/usage JSON.
function headersToUsage(text) {
  var h = {};
  String(text || "").split(/\r?\n/).forEach(function (line) {
    var i = line.indexOf(":");
    if (i > 0) h[line.slice(0, i).trim().toLowerCase()] = line.slice(i + 1).trim();
  });
  function win(k) {
    var u = h["anthropic-ratelimit-unified-" + k + "-utilization"];
    if (u === undefined || u === "" || isNaN(Number(u))) return null;
    var r = Number(h["anthropic-ratelimit-unified-" + k + "-reset"]);
    return {
      utilization: Math.round(Number(u) * 1000) / 10,
      resets_at: r ? new Date(r * 1000).toISOString() : null,
    };
  }
  var out = { five_hour: win("5h"), seven_day: win("7d") };
  if (!out.five_hour && !out.seven_day) return "";
  return JSON.stringify(out);
}

function run(argv) {
  var cmd = argv[0];
  if (cmd === "token") return extractToken(argv[1] || "", Number(argv[2]) || Date.now());
  if (cmd === "format") return formatUsage(argv[1] || "", argv[2] || "short", Number(argv[3]) || Date.now());
  if (cmd === "headers") return headersToUsage(argv[1] || "");
  return "usage: token|format|headers ...";
}

if (typeof module !== "undefined") {
  module.exports = { run: run, extractToken: extractToken, formatUsage: formatUsage, headersToUsage: headersToUsage };
}
