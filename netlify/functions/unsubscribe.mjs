// One-click unsubscribe, called by mail apps (the List-Unsubscribe header in
// sql/daily_reminders.sql). People who tap the link get unsubscribe.html.
const RPC = 'https://wwkpmeaoquehdjszewhy.supabase.co/rest/v1/rpc/email_unsubscribe';
const KEY = 'sb_publishable_hQhvIn8OcsH6PmAuFgd01Q_ItBnsboe';

export default async (req) => {
  const token = new URL(req.url).searchParams.get('t') || '';
  // Opening the address must not unsubscribe anyone: mail scanners follow links.
  if (req.method !== 'POST') return Response.redirect('https://voweluable.com/unsubscribe.html?t=' + encodeURIComponent(token), 302);
  if (!/^[0-9a-f-]{36}$/i.test(token)) return new Response('Bad link', { status: 400 });
  const r = await fetch(RPC, {
    method: 'POST', headers: { apikey: KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_token: token })
  });
  return new Response(r.ok ? 'Unsubscribed' : 'Please try again', { status: r.ok ? 200 : 502 });
};
