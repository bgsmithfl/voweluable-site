// The Estate: luxury items bought with savings (see sql/estate.sql).
// Anyone can tap the Estate button beside a name to see what that player owns.
// Signed-in players buy items from their own Estate. Until the SQL has been run nothing shows.
// Uses account, sbClient, money(), escHtml(), framedAvatarHtml(), loadAvatars()
// and spendable() from index.html. Amounts are in thousands, like savings.
(function () {
  var NAMES = {
    watch: 'Gold watch', car: 'Sports car', condo: 'Condo',
    yacht: 'Yacht', mansion: 'Mansion', island: 'Private island'
  };
  var items = null;      // [{ item, price }], cheapest first
  var showing = null;    // the open Estate: { id, name, owned: Set }
  var confirming = '';   // the item they tapped Buy on
  var box = document.getElementById('estateBox');
  var link = document.getElementById('estateLink');

  async function loadItems() {
    if (items) return true;
    try {
      var res = await sbClient.from('estate_items').select('item, price');
      if (res.error || !res.data.length) return false;
      items = res.data.filter(function (row) { return NAMES[row.item]; })
        .map(function (row) { return { item: row.item, price: Number(row.price) }; })
        .sort(function (a, b) { return a.price - b.price; });
      return true;
    } catch (e) { return false; }
  }
  // What a player owns, or null if it can't be loaded.
  async function loadOwned(id) {
    try {
      var res = await sbClient.from('estate_purchases').select('item').eq('user_id', id);
      return res.error ? null : new Set(res.data.map(function (row) { return row.item; }));
    } catch (e) { return null; }
  }
  function isMine() { return !!account && !!showing && showing.id === account.id; }

  function buyHtml(it) {
    var left = spendable() - it.price;
    if (confirming !== it.item) {
      return left < 0
        ? '<span class="estate-need">' + money(-left) + ' to go</span>'
        : '<button type="button" class="acct-btn" data-estate-buy="' + it.item + '" aria-label="Buy the ' + NAMES[it.item] + '">Buy</button>';
    }
    return '<div class="estate-confirm" id="estateConfirm" tabindex="-1"><p>Buy it for ' + money(it.price) +
      '? You\'ll have ' + money(left) + ' left.</p>' +
      '<button type="button" class="acct-btn" data-estate-yes="' + it.item + '">Buy it</button>' +
      '<button type="button" class="acct-btn ghost" data-estate-no>Not now</button></div>';
  }
  function cardHtml(it) {
    var has = showing.owned.has(it.item);
    // In their own Estate, things they can afford stay in color.
    var grey = !has && !(isMine() && spendable() >= it.price);
    return '<li class="estate-item' + (has ? '' : ' estate-missing') + (grey ? ' estate-grey' : '') + '">' +
      '<img src="/estate/' + it.item + '.webp" width="640" height="512" alt="">' +
      '<div class="estate-label"><b>' + NAMES[it.item] + '</b>' +
      '<span class="estate-price">' + (has || isMine() || !showing.owned.size ? money(it.price) : 'Not yet') + '</span>' +
      (isMine() ? (has ? '<span class="estate-owned">✓ Yours</span>' : buyHtml(it)) : '') +
      '</div></li>';
  }
  function draw(message) {
    var mine = isMine();
    var owned = items.filter(function (it) { return showing.owned.has(it.item); }).reverse();
    var rest = items.filter(function (it) { return !showing.owned.has(it.item); });
    var value = owned.reduce(function (sum, it) { return sum + it.price; }, 0);
    box.innerHTML =
      '<button type="button" class="estate-close" data-estate-close aria-label="Close">×</button>' +
      '<div class="estate-top">' + framedAvatarHtml(showing.id, showing.name) +
      '<h2 id="estateTitle">' + (mine ? 'Your Estate' : escHtml(showing.name) + '\'s Estate') + '</h2></div>' +
      // An empty Estate says so and shows what there is to buy.
      (!owned.length ? '<div class="estate-empty"><b>' + (mine ? 'Your Estate starts here' : 'This lot is still empty') + '</b>' +
        (mine ? 'Pick your first purchase below. Everyone can see what you own.' :
          escHtml(showing.name) + ' hasn\'t bought anything yet. Here\'s what there is to collect.') + '</div>' :
      '<div class="estate-value"><div><span>Estate value</span><b>' + money(value) + '</b></div>' +
      '<div><span>Collected</span><i>' + owned.length + ' of ' + items.length + '</i></div></div>') +
      (mine ? '<p class="estate-hint">You have <b>' + money(spendable()) + '</b> to spend. It\'s play money, never real money. Buying never lowers your savings total or your Top Savers spot.</p>' : '') +
      '<p class="estate-msg" role="status">' + escHtml(message || '') + '</p>' +
      '<ul class="estate-grid">' + owned.concat(rest).map(cardHtml).join('') + '</ul>' +
      (mine ? '' : account ? '<button type="button" class="acct-btn" data-estate-mine>Go to your own Estate</button>' :
        '<div class="estate-join"><p>Want an Estate of your own? Play the daily game with a free account, and the Vowel Bucks you don\'t spend are yours to buy these with.</p>' +
        '<button type="button" class="acct-btn" data-estate-join>Create a free account</button></div>');
  }
  async function open(id, name) {
    var me = account;
    if (!await loadItems()) return;
    var mine = !!me && id === me.id;
    var loaded = await Promise.all([loadOwned(id), loadAvatars([id]), mine ? loadShop(id) : null]);
    if (account !== me || !loaded[0]) return;
    // Their own money to spend has to be known before anything is offered.
    if (mine && (!shop || shop.id !== id)) return;
    showing = { id: id, name: name, owned: loaded[0] };
    confirming = '';
    draw('');
    if (!box.open) box.showModal();
    box.scrollTop = 0;
  }
  async function buy(key) {
    var me = account;
    var it = items.find(function (row) { return row.item === key; });
    box.querySelectorAll('button').forEach(function (b) { b.disabled = !b.hasAttribute('data-estate-close'); });
    var result = '';
    try {
      var res = await sbClient.rpc('buy_estate_item', { p_item: key, p_price: it.price });
      if (!res.error) result = res.data;
    } catch (e) {}
    if (account !== me) return;
    confirming = '';
    shop = null;      // read prices and money to spend again
    items = null;
    var owned = (await Promise.all([loadItems(), loadOwned(me.id), loadShop(me.id)]))[1];
    if (account !== me) return;
    showMyAvatar();   // the money to spend shown there has changed too
    refreshLink();
    if (!isMine()) return;
    if (!items || !owned || !shop) { box.close(); return; }
    showing.owned = owned;
    draw(
      result === 'bought' ? 'The ' + NAMES[key].toLowerCase() + ' is yours!' :
      result === 'owned' ? 'You already own that one.' :
      result === 'price changed' ? 'That price just changed. Please look again.' :
      result === 'not enough' ? "You don't have enough savings for that one yet." :
      "We couldn't confirm that. Please check your Estate before trying again.");
    box.scrollTop = 0;
  }
  box.addEventListener('click', function (e) {
    if (e.target === box || e.target.closest('[data-estate-close]')) { box.close(); return; }
    if (e.target.closest('[data-estate-join]')) {
      box.close();
      document.getElementById('saveSignUpBtn').click();   // goes to the sign-up box
      return;
    }
    if (e.target.closest('[data-estate-mine]')) { if (account) open(account.id, account.name); return; }
    var b = e.target.closest('[data-estate-buy], [data-estate-yes], [data-estate-no]');
    if (!b || !isMine()) return;
    if (b.dataset.estateYes) { buy(b.dataset.estateYes); return; }
    var was = confirming;
    confirming = b.dataset.estateBuy || '';
    draw('');
    var next = document.getElementById('estateConfirm') || box.querySelector('[data-estate-buy="' + was + '"]');
    if (next) { next.focus({ preventScroll: true }); next.scrollIntoView({ block: 'nearest' }); }
  });
  box.addEventListener('close', function () { showing = null; box.innerHTML = ''; });

  // The link under the player's own avatar.
  async function refreshLink() {
    var me = account;
    if (!me || !await loadItems()) { link.style.display = 'none'; return; }
    var owned = await loadOwned(me.id);
    if (account !== me) return;
    link.style.display = owned ? '' : 'none';
    if (owned) link.textContent = '🏛️ Your Estate: ' + owned.size + ' of ' + items.length + ' collected';
    addButtons();      // the board may have been drawn before they signed in
  }
  link.addEventListener('click', function () { if (account) open(account.id, account.name); });

  // Puts an Estate button beside each name on the board.
  async function addButtons() {
    var tip = document.getElementById('estateTip');
    if (!await loadItems()) { tip.style.display = 'none'; return; }
    var rows = document.querySelectorAll('#lbTableBody tr[data-uid]');
    rows.forEach(function (tr) {
      var who = tr.querySelector('.lb-who') || tr.cells[1];
      var btn = tr.querySelector('.estate-btn');
      if (!btn) {
        // The name without the lines under it, or the "(you)" after it.
        var text = (tr.querySelector('.lb-who > div') || tr.cells[1]).cloneNode(true);
        text.querySelectorAll('.founder-caption, .saver-badge').forEach(function (el) { el.remove(); });
        btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'estate-btn';
        btn.dataset.name = text.textContent.replace(/ \(you\)$/, '').trim();
        btn.setAttribute('aria-label', 'See ' + btn.dataset.name + "'s Estate");
        btn.title = btn.dataset.name + "'s Estate";
        btn.innerHTML = '<svg aria-hidden="true"><use href="#estateIcon"></use></svg><span>Estate</span>';
      }
      if (who.lastElementChild !== btn) who.append(btn);
    });
    tip.style.display = rows.length ? '' : 'none';
  }
  document.getElementById('lbTableBody').addEventListener('click', function (e) {
    var btn = e.target.closest('.estate-btn');
    if (btn) open(btn.closest('tr').dataset.uid, btn.dataset.name);
  });
  window.estate = { addButtons: addButtons, refreshLink: refreshLink };
  addButtons();
  refreshLink();
})();
