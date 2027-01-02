// Computer rivals: Robo Penny and Robo Buck play each day's official
// letters so there is always a score to beat. They are not players: each score
// is worked out here from the day's number and never saved, so a rival can't
// take a rank, be champion, win the daily bonus or count as a player.
// Uses the board and scoring rules, WORD_LIST_RAW and handNumber() from index.html.
(function () {
  // spot: the chance of finding a word, by its length. max: most words in three minutes.
  const RIVALS = [
    { name: 'Robo Penny', level: 'Easy', max: 12, spot: { 3: .20, 4: .14, 5: .08, 6: .035, 7: .02 } },
    { name: 'Robo Buck', level: 'Medium', max: 18, spot: { 3: .32, 4: .25, 5: .16, 6: .08, 7: .045 } },
    // Resting for now. Take out resting to bring Ben back.
    { name: 'Robo Ben', resting: true, level: 'Hard', max: 24, spot: { 3: .42, 4: .36, 5: .27, 6: .16, 7: .10 } },
  ];

  // The day's letters, dealt the same way as generateRound().
  function dealBoard(hn) {
    const rng = mulberry32(hn);
    const hard = shuffled(HARD_CONSONANTS, rng)[0];
    const easy = shuffled(EASY_CONSONANTS, rng).slice(0, 5);
    const base = shuffled([hard, ...easy.slice(0, 2)], rng);
    const vowels = shuffled(VOWELS, rng);
    return { base: [...base, vowels[0]], slots: vowels.slice(1, 4).map((vowel, i) => ({ vowel, free: easy[2 + i] })) };
  }
  function canSpell(word, tiles) {
    const left = tiles.slice();
    return [...word].every(letter => {
      const i = left.indexOf(letter);
      if (i < 0) return false;
      left.splice(i, 1);
      return true;
    });
  }
  const wordPoints = words => words.reduce((sum, word) => sum + scoreForWord(word), 0);

  // The letters worth the most within the day's budget, and every word they make.
  function bestLetters(hn) {
    const board = dealBoard(hn);
    const all = new Set([...board.base, ...board.slots.flatMap(s => [s.vowel, s.free])]);
    const words = WORD_LIST_RAW.toUpperCase().split('\n')
      .filter(w => w.length >= 3 && w.length <= 7 && [...w].every(letter => all.has(letter)));
    let best = null;
    for (let pick = 0; pick < 8; pick++) {
      const buys = board.slots.map((s, i) => !!(pick >> i & 1));
      const left = board.slots.reduce((cash, s, i) => cash - (buys[i] ? VOWEL_COSTS[s.vowel] : 0), BASE_BUDGET);
      if (left < 0) continue;
      const tiles = [...board.base, ...board.slots.map((s, i) => buys[i] ? s.vowel : s.free)];
      const found = words.filter(w => canSpell(w, tiles));
      const total = wordPoints(found) + cashBonusPoints(left);
      if (!best || total > best.total) best = { words: found, left, total };
    }
    return best;
  }

  // Each rival finds the easier one's words and more, so Hard is never below Easy.
  function playDay(hn) {
    const { words, left } = bestLetters(hn);
    const rng = mulberry32(hn * 7 + 1);
    const tries = shuffled(words, rng).map(word => ({ word, luck: rng() }));
    const found = new Set();
    return RIVALS.map(r => {
      tries.forEach(t => { if (found.size < r.max && t.luck < r.spot[t.word.length]) found.add(t.word); });
      return { name: r.name, level: r.level, resting: r.resting, score: wordPoints([...found]) + cashBonusPoints(left) };
    }).filter(r => !r.resting);
  }

  const ROBOT = '<svg viewBox="0 0 28 28" width="28" height="28" aria-hidden="true"><path d="M14 3v4" stroke="#8fd3ff" stroke-width="2"/><circle cx="14" cy="3" r="2" fill="#8fd3ff"/><rect x="4" y="7" width="20" height="16" rx="4" fill="#8fd3ff"/><path d="M1 12h3v6H1zM24 12h3v6h-3z" fill="#5aa9d8"/><circle cx="10" cy="14" r="2.3" fill="#0B1220"/><circle cx="18" cy="14" r="2.3" fill="#0B1220"/><path d="M10 19h8" stroke="#0B1220" stroke-width="2"/></svg>';
  let played = null;   // { hn, rivals }

  // Puts the rivals into today's scores, in score order but with no place number.
  // A player goes above a rival on the same score.
  function show(hn, mode) {
    const note = document.getElementById('robotNote');
    const body = document.getElementById('lbTableBody');
    body.querySelectorAll('.lb-robot').forEach(row => row.remove());
    const ready = mode === 'scores' && body.querySelector('tr[data-uid], .lb-empty');
    note.style.display = ready ? '' : 'none';
    if (!ready) return;
    if (!played || played.hn !== hn) played = { hn, rivals: playDay(hn) };
    const players = [...body.querySelectorAll('tr[data-uid]')];
    const points = row => parseInt(row.querySelector('.lb-score').textContent, 10);
    played.rivals.slice().reverse().forEach(r => {
      const row = document.createElement('tr');
      const next = players.find(p => points(p) < r.score);
      // The short view starts with a real player whenever someone has played.
      row.className = 'lb-robot' + (next && next === players[0] ? ' robot-ahead' : '');
      row.innerHTML = '<td class="lb-rank"></td><td><div class="lb-who">' + ROBOT + '<div>' + r.name +
        '<small>Computer · ' + r.level + '</small></div></div></td><td></td><td class="lb-score">' + r.score + ' pts</td>';
      const gap = next && next.previousElementSibling;
      body.insertBefore(row, gap && gap.classList.contains('lb-gap') ? gap : next || null);
    });
  }
  window.rivals = { show, playDay, dealBoard };
  // The list may have been drawn before this file loaded.
  if (document.getElementById('lbTabScores').classList.contains('active')) show(handNumber(), 'scores');
})();
