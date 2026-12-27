// Live "Challenge scores" list on each archive page (see sql/challenge_scores.sql).
// The rest of the page is built overnight; these scores keep arriving, so they
// load when the page is opened. If loading fails the section stays hidden.
(function () {
  var box = document.getElementById('challengeScores');
  if (!box) return;
  var KEY = 'sb_publishable_hQhvIn8OcsH6PmAuFgd01Q_ItBnsboe';
  fetch('https://wwkpmeaoquehdjszewhy.supabase.co/rest/v1/rpc/challenge_board?p_hand=' + box.dataset.hand, {
    headers: { apikey: KEY }
  }).then(function (r) {
    if (!r.ok) throw new Error(r.status);
    return r.json();
  }).then(function (rows) {
    var table = box.querySelector('table');
    rows.forEach(function (row) {
      var tr = table.insertRow();
      tr.insertCell().textContent = row.place;
      tr.insertCell().textContent = row.name;
      var pts = tr.insertCell();
      pts.className = 'pts';
      pts.textContent = row.score + ' pts';
    });
    table.hidden = !rows.length;
    box.querySelector('.none').hidden = !!rows.length;
    box.hidden = false;
  }).catch(function () {});
})();
