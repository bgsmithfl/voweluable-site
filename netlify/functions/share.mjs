// Facebook result links. /share is the page Facebook reads to build a post, and
// /share.png is that result drawn as a picture. People who click the post go
// straight on to the same board as a challenge.
import zlib from 'node:zlib';
import { BG, SHEET, MAP } from '../lib/share-art.mjs';

export const config = { path: ['/share', '/share.png'] };

export default async (req) => {
  const url = new URL(req.url);
  const r = readResult(url.searchParams);
  if (!r) return Response.redirect(url.origin + (url.pathname === '/share.png' ? '/social-share.png' : '/'), 302);
  if (url.pathname === '/share.png') {
    return new Response(drawResult(r), {
      headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=604800' }
    });
  }
  return new Response(sharePage(url.origin, r), {
    headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'public, max-age=3600' }
  });
};

// c: game date, s: score, w: words, r: rank, k: streak, t: tiles, by: player name.
export function readResult(q) {
  const c = q.get('c') || '';
  if (!/^20\d{2}(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])$/.test(c)) return null;
  const num = (k, max) => Math.max(0, Math.min(max, parseInt(q.get(k), 10) || 0));
  const t = q.get('t') || '';
  return {
    c, s: num('s', 9999), w: num('w', 999), r: num('r', 9999), k: num('k', 9999),
    t: /^[cavy]{1,10}$/.test(t) ? t : '',
    by: (q.get('by') || 'A friend').trim().slice(0, 24) || 'A friend'
  };
}

// Same numbering as displayGameNumber in index.html: 2-digit year, then day of year.
export function gameNumber(c) {
  const y = +c.slice(0, 4);
  const day = Math.round((Date.UTC(y, +c.slice(4, 6) - 1, +c.slice(6, 8)) - Date.UTC(y, 0, 1)) / 864e5) + 1;
  return String(y % 100).padStart(2, '0') + String(day).padStart(3, '0');
}

const esc = (s) => String(s).replace(/[&<>"']/g, (ch) => '&#' + ch.charCodeAt(0) + ';');

function sharePage(origin, r) {
  const q = new URLSearchParams({ c: r.c, s: r.s, w: r.w, r: r.r, k: r.k, t: r.t });
  const image = origin + '/share.png?' + q;
  q.set('by', r.by);
  const self = origin + '/share?' + q;
  const play = origin + '/?' + new URLSearchParams({ c: r.c, s: r.s, by: r.by, utm_source: 'fbshare' });
  const title = `I scored ${r.s.toLocaleString('en-US')} pts on Voweluable #${gameNumber(r.c)}. Can you beat me?`;
  return `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
<meta name="googlebot" content="noindex">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Voweluable">
<meta property="og:url" content="${esc(self)}">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="Play the same board. The free daily word game where vowels cost fake money.">
<meta property="og:image" content="${esc(image)}">
<meta property="og:image:type" content="image/png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<script>location.replace(${JSON.stringify(play).replace(/</g, '\\u003c')});</script>
</head><body style="background:#0b1220;color:#F5EFE0;font-family:Arial,sans-serif;text-align:center;padding:40px">
<p>${esc(title)}</p><p><a style="color:#E3B23C" href="${esc(play)}">Play this board</a></p>
</body></html>`;
}

// ---- Picture: stamp ready-drawn letters and tiles onto the background ----
let art;
function drawResult(r) {
  art = art || { bg: decodePng(BG), sheet: decodePng(SHEET) };
  const out = { w: art.bg.w, h: art.bg.h, data: Buffer.from(art.bg.data) };
  stamp(out, 'mid', 'DAILY #' + gameNumber(r.c), 112, 0);
  stamp(out, 'tile', r.t, 190, 14);
  stamp(out, 'big', r.s.toLocaleString('en-US') + ' pts', 306, 0);
  const facts = [];
  if (r.w) facts.push(r.w + (r.w === 1 ? ' word' : ' words'));
  if (r.r) facts.push('Rank #' + r.r);
  if (r.k) facts.push(r.k + '-day streak');
  stamp(out, 'mid', facts.join('  ·  '), 474, 0);
  return encodePng(out);
}

function stamp(out, set, text, top, gap) {
  const boxes = [...text].map((ch) => MAP[set][ch]).filter(Boolean);
  let left = Math.round((out.w - boxes.reduce((sum, b) => sum + b[2] + gap, -gap)) / 2);
  const src = art.sheet;
  for (const [bx, by, w, h] of boxes) {
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const i = ((by + y) * src.w + bx + x) * 4, o = ((top + y) * out.w + left + x) * 4, a = src.data[i + 3] / 255;
      if (a) for (let k = 0; k < 3; k++) out.data[o + k] = Math.round(src.data[i + k] * a + out.data[o + k] * (1 - a));
    }
    left += w + gap;
  }
}

// Enough PNG for our own art: 8-bit RGB or RGBA, not interlaced.
function decodePng(base64) {
  const buf = Buffer.from(base64, 'base64'), idat = [];
  let w, h, bpp;
  for (let p = 8; p < buf.length;) {
    const len = buf.readUInt32BE(p), type = buf.toString('latin1', p + 4, p + 8), body = buf.subarray(p + 8, p + 8 + len);
    if (type === 'IHDR') { w = body.readUInt32BE(0); h = body.readUInt32BE(4); bpp = body[9] === 6 ? 4 : 3; }
    if (type === 'IDAT') idat.push(body);
    p += len + 12;
  }
  const raw = zlib.inflateSync(Buffer.concat(idat)), row = w * bpp, data = Buffer.alloc(w * h * 4, 255);
  let prev = Buffer.alloc(row);
  for (let y = 0; y < h; y++) {
    const filter = raw[y * (row + 1)], line = Buffer.from(raw.subarray(y * (row + 1) + 1, (y + 1) * (row + 1)));
    for (let i = 0; i < row; i++) {
      const a = i >= bpp ? line[i - bpp] : 0, b = prev[i], c = i >= bpp ? prev[i - bpp] : 0;
      if (filter === 1) line[i] += a;
      else if (filter === 2) line[i] += b;
      else if (filter === 3) line[i] += (a + b) >> 1;
      else if (filter === 4) {
        const pa = Math.abs(b - c), pb = Math.abs(a - c), pc = Math.abs(a + b - 2 * c);
        line[i] += pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      }
    }
    for (let x = 0; x < w; x++) line.copy(data, (y * w + x) * 4, x * bpp, (x + 1) * bpp);
    prev = line;
  }
  return { w, h, data };
}

function encodePng({ w, h, data }) {
  const raw = Buffer.alloc(h * (w * 3 + 1));
  for (let y = 0, o = 0; y < h; y++) {
    raw[o++] = 0;
    for (let x = 0; x < w; x++) { const i = (y * w + x) * 4; raw[o++] = data[i]; raw[o++] = data[i + 1]; raw[o++] = data[i + 2]; }
  }
  const chunk = (type, body) => {
    const c = Buffer.concat([Buffer.alloc(4), Buffer.from(type, 'latin1'), body, Buffer.alloc(4)]);
    c.writeUInt32BE(body.length, 0);
    c.writeUInt32BE(crc32(c.subarray(4, 8 + body.length)), 8 + body.length);
    return c;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(w, 0); head.writeUInt32BE(h, 4); head[8] = 8; head[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', head),
    chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}

function crc32(buf) {
  let c = -1;
  for (const byte of buf) { c ^= byte; for (let k = 0; k < 8; k++) c = (c >>> 1) ^ (c & 1 ? 0xEDB88320 : 0); }
  return ~c >>> 0;
}
