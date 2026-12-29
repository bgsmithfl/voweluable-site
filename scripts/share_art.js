// Redraws the pictures behind Facebook result links and writes netlify/lib/share-art.mjs.
// Only needed when the design changes: node scripts/share_art.js   (needs Playwright)
const fs = require('fs'), path = require('path');
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  const art = await page.evaluate(() => {
    const FONT = 'Arial, "Liberation Sans", sans-serif';
    const canvas = (w, h) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; };
    const round = (x, l, t, w, h, r) => { x.beginPath(); x.roundRect(l, t, w, h, r); };

    // Background, at Facebook's link picture size.
    const bg = canvas(1200, 630), b = bg.getContext('2d');
    b.fillStyle = '#0b1220'; b.fillRect(0, 0, 1200, 630);
    const g = b.createRadialGradient(600, 320, 40, 600, 320, 620);
    g.addColorStop(0, 'rgba(227,178,60,0.22)'); g.addColorStop(1, 'rgba(227,178,60,0)');
    b.fillStyle = g; b.fillRect(0, 0, 1200, 630);
    b.font = '800 76px ' + FONT; b.textAlign = 'left';
    const v = b.measureText('VOWEL').width, u = b.measureText('UABLE').width, l = 600 - (v + u) / 2;
    b.fillStyle = '#F5EFE0'; b.fillText('VOWEL', l, 96);
    b.fillStyle = '#E3B23C'; b.fillText('UABLE', l + v, 96);
    b.textAlign = 'center'; b.font = '800 46px ' + FONT; b.fillStyle = '#34C77B';
    b.fillText('Can you beat me? Play free at voweluable.com', 600, 590);

    // Letters, digits and tiles, packed in rows. Each entry: [left, top, width, height].
    const sheet = canvas(1400, 420), s = sheet.getContext('2d'), map = {};
    let x = 0, y = 0;
    const row = (name, chars, font, color, h) => {
      s.font = font; s.fillStyle = color; s.textBaseline = 'middle'; x = 0; map[name] = {};
      for (const ch of chars) {
        const w = Math.ceil(s.measureText(ch).width);
        s.fillText(ch, x, y + h / 2); map[name][ch] = [x, y, w, h]; x += w + 6;
      }
      y += h;
    };
    row('big', '0123456789, pts', '800 150px ' + FONT, '#E3B23C', 170);
    row('mid', '0123456789wordsRank#day-tekDAILY ·'.split('').filter((c, i, a) => a.indexOf(c) === i), '700 42px ' + FONT, '#F5EFE0', 60);
    map.tile = {}; x = 0; y += 4;
    for (const [k, color] of [['c', '#F2914B'], ['a', '#F5EFE0'], ['v', '#34C77B'], ['y', '#E3B23C']]) {
      s.fillStyle = color; round(s, x, y, 96, 96, 17); s.fill();
      if (k === 'a') {
        s.lineWidth = 3; s.strokeStyle = 'rgba(0,0,0,0.45)'; s.setLineDash([9, 7]);
        round(s, x + 5, y + 5, 86, 86, 12); s.stroke(); s.setLineDash([]);
      }
      s.fillStyle = 'rgba(255,255,255,0.28)'; round(s, x + 7, y + 7, 82, 34, 9); s.fill();
      map.tile[k] = [x, y, 96, 96]; x += 100;
    }
    return { bg: bg.toDataURL().split(',')[1], sheet: sheet.toDataURL().split(',')[1], map };
  });
  await browser.close();
  fs.writeFileSync(path.join(__dirname, '../netlify/lib/share-art.mjs'),
    '// Made by scripts/share_art.js. Do not edit by hand.\n' +
    'export const MAP = ' + JSON.stringify(art.map) + ';\n' +
    "export const BG = '" + art.bg + "';\nexport const SHEET = '" + art.sheet + "';\n");
})();
