// Anonymous visit counts (see sql/traffic_and_optins.sql). Records where a visit
// came from and whether an official game or a challenge was finished. Sends no name, email or
// visitor id. Fire-and-forget: a failure here never affects the game.
(function () {
  var URL_ = 'https://wwkpmeaoquehdjszewhy.supabase.co/rest/v1/site_visits';
  var KEY = 'sb_publishable_hQhvIn8OcsH6PmAuFgd01Q_ItBnsboe';
  var off = navigator.doNotTrack === '1' || navigator.globalPrivacyControl === true ||
    !/(^|\.)voweluable\.com$/.test(location.hostname);

  function clean(s) {
    return String(s || '').toLowerCase().replace(/^www\./, '').replace(/[^a-z0-9._-]/g, '').slice(0, 60);
  }
  function findSource() {
    var q = new URLSearchParams(location.search);
    var tagged = clean(q.get('utm_source'));
    if (tagged) return tagged;
    var from = '';
    try { from = document.referrer ? new URL(document.referrer).hostname : ''; } catch (e) {}
    if (from && !/(^|\.)voweluable\.com$/.test(from)) return clean(from) || 'other';
    return q.get('c') ? 'challenge-link' : 'direct';
  }
  function send(stage, days) {
    if (off) return;
    var source = 'direct';
    try { source = sessionStorage.getItem('vb_source') || source; } catch (e) {}
    try {
      fetch(URL_, {
        method: 'POST', keepalive: true,
        headers: { apikey: KEY, 'Content-Type': 'application/json', Prefer: 'return=minimal' },
        body: JSON.stringify({ stage: stage, source: source, page: location.pathname.slice(0, 80) || '/', days_since_last: days })
      }).catch(function () {});
    } catch (e) {}
  }
  window.vbVisitFinished = function () { send('finish', null); };
  window.vbChallengeFinished = function () { send('challenge', null); };   // needs sql/challenge_finishes.sql

  if (off) return;
  try {
    if (sessionStorage.getItem('vb_source')) return;   // already counted this visit
    sessionStorage.setItem('vb_source', findSource());
    var d = new Date(), today = Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 864e5;
    var last = parseInt(localStorage.getItem('vb_last_visit'), 10);
    localStorage.setItem('vb_last_visit', String(today));
    send('visit', isNaN(last) ? null : Math.min(3650, Math.max(0, today - last)));
  } catch (e) {}
})();
