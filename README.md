# voweluable-site

The live voweluable.com site **plus** the nightly automation that keeps it fed:

- `index.html`, `service-worker.js`, favicons… — the game (deploying = editing these here)
- `scripts/archive_gen.py` — builds `/archive/`: one SEO page per completed board
  (board letters, era-correct vowel prices, champion, full scoreboard, best findable
  words pulled from the game's own dictionary) + archive index + sitemap.xml
- `scripts/daily_champion.py` — yesterday's champion card + Facebook post text
  → `output/latest/` (records get a starburst card and an AUDIT-FIRST warning;
  dethronings get the toppled crown; streaks get labeled)
- `.github/workflows/nightly.yml` — runs both at 12:30 AM ET, commits, and the
  commit triggers a Netlify deploy. Today's board is never revealed early.

## One-time setup (~15 min)
1. **Create a PRIVATE GitHub repo** named `voweluable-site`; upload everything in
   this folder (drag the whole folder contents into "Add file → Upload files";
   verify `.github/workflows/nightly.yml` survived — if not, create it via
   "Add file → Create new file" and paste).
   NOTE: repo is private, but the SITE is public anyway — private just hides the scripts.
2. **Secrets** — repo → Settings → Secrets and variables → Actions → add
   `SUPABASE_URL` and `SUPABASE_ANON_KEY` (Supabase → Settings → API; anon key,
   NOT service_role).
3. **Link Netlify to the repo** — Netlify → your Voweluable site →
   Site configuration → Build & deploy → "Link repository" → GitHub →
   `voweluable-site`, branch `main`. Build command: none. Publish directory: `.`
   (netlify.toml already says this). From now on every commit deploys;
   drag-and-drop is retired.
4. **First run** — repo → Actions → "Nightly archive + champion card" →
   Run workflow. This BACKFILLS the entire archive (every day ever played),
   rebuilds sitemap.xml, and produces today's card in `output/latest/`.
   Netlify deploys it automatically. Check voweluable.com/archive/.
5. **Tell Google** — Google Search Console (search.google.com/search-console),
   add property voweluable.com (DNS or HTML-file verification), submit
   `https://voweluable.com/sitemap.xml`. This is what makes the archive
   pages start earning search traffic.

## Facebook posts
`.github/workflows/facebook.yml` runs `scripts/facebook_post.py` after each nightly
build and posts yesterday's card and `post.txt` to the Voweluable Page.
- Needs one Actions secret, `FB_PAGE_TOKEN` (a never-expiring Page access token).
  Until it exists, nothing is posted.
- A day that is already on the Page is skipped, so posting by hand is still fine.
- New records are checked word by word first (`scripts/record_audit.py`): dictionary,
  tiles, prices, points, repeats and game day. If all of it adds up, the record posts
  itself. If not, it is held and the run shows as failed, with the reason. To post it
  anyway: Actions → "Facebook champion post" → Run workflow → "Post a record I have
  checked" (the same day, because it always posts yesterday's card).
- The check needs `sql/champion_audit.sql` run once in Supabase. Until then, records are held.
- "Re-check every past record" in the same menu audits all of them and posts nothing.
- "Check the connection" in the same menu tests the token without posting.

## Facebook Reels
`.github/workflows/reels.yml` runs `scripts/facebook_reel.py`. To schedule a Reel, add two
files to `reels/`, named for the Eastern publish time: `2026-12-27-1700.mp4` (vertical,
3 to 90 seconds) and `2026-12-27-1700.txt` (the caption). Once they are on `main`, the
Reel is handed to Facebook, which publishes it at that time.
- Merge at least 20 minutes, and at most 29 days, before the publish time.
- To change or cancel one after that, use Meta Business Suite. Editing the files does nothing.
- A Reel is never sent twice: each one gets a `reel/<name>` tag, and a Reel whose caption
  is already on the Page is skipped.
- Files in `reels/` are public on the site as soon as they are merged.

## Facebook daily challenge
`.github/workflows/daily-challenge.yml` runs `scripts/facebook_daily.py` each day. It makes
the "You have $10,000. Which do you buy?" picture from that day's real free vowel and vowel prices,
and hands it to Facebook a day ahead. Facebook publishes it at 7 PM Eastern.
- To stop one day's post, delete it in Meta Business Suite (Planner). It won't be sent again.
- To stop all of them: Actions → "Facebook daily challenge" → "..." → Disable workflow.
- Never show consonants in the picture: the game hides them until the clock starts.
- If vowel prices change, delete the post already waiting for the next evening: it has the old prices.
- "Check the posts" in the Run workflow menu makes the pictures and posts nothing.

## Challenge scores
A signed-in player's first try at a past board (from a challenge link) goes on that day's
Challenge scores list: after the round in `index.html`, and on the day's archive page via
`challenge-scores.js`. It never touches the official leaderboard, champions or streaks.
- Needs `sql/challenge_scores.sql` run once in Supabase. Until then, the lists stay hidden.

## Daily routine after setup
Nothing. Only a record that fails its check needs you (see above).

## Updating the game itself
Edit `index.html` in GitHub (or upload a replacement), **bump CACHE_NAME in
`service-worker.js`** in the same commit, commit → Netlify deploys.

## Era note
`scripts/common.py` → `TATER_RULE_HN = 20260915` marks the repricing date so old
archive pages show the historically correct prices. If prices ever change again,
add a new era there.
