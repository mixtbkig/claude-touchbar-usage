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

// ---- Minimal SHA-1 / HMAC / PBKDF2 (pure JS, so JXA needs nothing extra) ----
// Used to derive the Chromium cookie key from the "Claude Safe Storage" password.
function utf8Bytes(str) {
  var out = [], s = unescape(encodeURIComponent(str));
  for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i));
  return out;
}

function sha1(bytes) {
  var h0 = 0x67452301, h1 = 0xefcdab89, h2 = 0x98badcfe, h3 = 0x10325476, h4 = 0xc3d2e1f0;
  var ml = bytes.length * 8, m = bytes.slice();
  m.push(0x80);
  while (m.length % 64 !== 56) m.push(0);
  for (var i = 7; i >= 0; i--) m.push(i >= 4 ? 0 : (ml >>> (i * 8)) & 0xff);
  var w = new Array(80);
  for (var off = 0; off < m.length; off += 64) {
    for (var j = 0; j < 16; j++)
      w[j] = (m[off + j * 4] << 24) | (m[off + j * 4 + 1] << 16) | (m[off + j * 4 + 2] << 8) | m[off + j * 4 + 3];
    for (j = 16; j < 80; j++) {
      var x = w[j - 3] ^ w[j - 8] ^ w[j - 14] ^ w[j - 16];
      w[j] = (x << 1) | (x >>> 31);
    }
    var a = h0, b = h1, c = h2, d = h3, e = h4;
    for (j = 0; j < 80; j++) {
      var f, k;
      if (j < 20) { f = (b & c) | (~b & d); k = 0x5a827999; }
      else if (j < 40) { f = b ^ c ^ d; k = 0x6ed9eba1; }
      else if (j < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8f1bbcdc; }
      else { f = b ^ c ^ d; k = 0xca62c1d6; }
      var t = (((a << 5) | (a >>> 27)) + f + e + k + w[j]) | 0;
      e = d; d = c; c = (b << 30) | (b >>> 2); b = a; a = t;
    }
    h0 = (h0 + a) | 0; h1 = (h1 + b) | 0; h2 = (h2 + c) | 0; h3 = (h3 + d) | 0; h4 = (h4 + e) | 0;
  }
  var out = [];
  [h0, h1, h2, h3, h4].forEach(function (h) { out.push((h >>> 24) & 0xff, (h >>> 16) & 0xff, (h >>> 8) & 0xff, h & 0xff); });
  return out;
}

function hmacSha1(key, msg) {
  if (key.length > 64) key = sha1(key);
  var ik = [], ok = [];
  for (var i = 0; i < 64; i++) { var b = key[i] || 0; ik.push(b ^ 0x36); ok.push(b ^ 0x5c); }
  return sha1(ok.concat(sha1(ik.concat(msg))));
}

// PBKDF2-HMAC-SHA1, one block is enough for a 16-byte key.
function pbkdf2Hex(password, salt, iterations, len) {
  var p = utf8Bytes(password), u = hmacSha1(p, utf8Bytes(salt).concat([0, 0, 0, 1])), t = u.slice();
  for (var i = 1; i < iterations; i++) {
    u = hmacSha1(p, u);
    for (var j = 0; j < t.length; j++) t[j] ^= u[j];
  }
  return t.slice(0, len).map(function (b) { return (b < 16 ? "0" : "") + b.toString(16); }).join("");
}

// Pick an organization uuid from claude.ai /api/organizations.
function pickOrg(text) {
  var orgs;
  try { orgs = JSON.parse(text); } catch (e) { return ""; }
  if (!orgs || !orgs.length) return "";
  for (var i = 0; i < orgs.length; i++) {
    var caps = orgs[i].capabilities || [];
    if (caps.indexOf("claude_max") >= 0 || caps.indexOf("claude_pro") >= 0) return orgs[i].uuid;
  }
  for (i = 0; i < orgs.length; i++) if ((orgs[i].capabilities || []).indexOf("chat") >= 0) return orgs[i].uuid;
  return orgs[0].uuid || "";
}

function run(argv) {
  var cmd = argv[0];
  if (cmd === "token") return extractToken(argv[1] || "", Number(argv[2]) || Date.now());
  if (cmd === "format") return formatUsage(argv[1] || "", argv[2] || "short", Number(argv[3]) || Date.now());
  if (cmd === "cookiekey") return pbkdf2Hex(argv[1] || "", "saltysalt", 1003, 16);
  if (cmd === "pickorg") return pickOrg(argv[1] || "");
  return "usage: token|format|cookiekey|pickorg ...";
}

if (typeof module !== "undefined") {
  module.exports = { run: run, extractToken: extractToken, formatUsage: formatUsage, pbkdf2Hex: pbkdf2Hex, pickOrg: pickOrg };
}
