#!/usr/bin/env python3
"""Schedules the daily challenge picture on the Voweluable Facebook Page for 7 PM Eastern.

Usage: facebook_daily.py [check | schedule | make YYYY-MM-DD]
  check      make the pictures and captions and test the token; posts nothing (default)
  schedule   hand today's and tomorrow's to Facebook, which publishes each at 7 PM Eastern
  make       make the picture and caption for any day, without contacting Facebook

GitHub often starts jobs hours late, so each post is handed over a day ahead and
Facebook does the timing. The picture never shows consonants: the game hides the three
starting ones until the clock starts.

A day is never sent twice: a git tag (challenge/<game number>) is made once
Facebook accepts it, and the Page's own posts are searched for that game number.
"""
import base64, datetime, io, json, os, re, subprocess, sys, tempfile, uuid
from zoneinfo import ZoneInfo

sys.path.insert(0, os.path.dirname(__file__))
from common import derive_board, display_game_number, play_money
from facebook_post import PostError, call, get_page
from facebook_reel import tag_api

ET = ZoneInfo("America/New_York")
POST_AT = datetime.time(19, 0)
LAST_CALL = datetime.time(21, 30)            # a very late run still posts until this time
MIN_LEAD = datetime.timedelta(minutes=15)    # Facebook needs 10
LINK = "https://voweluable.com/?utm_source=fbpage"
OUT = "daily-challenge"

PAGE = """<!DOCTYPE html><meta charset=utf-8><style>
*{box-sizing:border-box;margin:0}
body{width:1080px;height:1350px;background:#000;font-family:Inter;color:#fff;text-align:center;position:relative;overflow:hidden}
.bg{position:absolute;inset:0;z-index:-1;background:radial-gradient(ellipse 75% 45% at 50% 54%,#2c4a08 0,#000 100%)}
.logo{height:212px;margin:0 60px;background:url(@LOGO@) 50% 46%/100% auto no-repeat;mix-blend-mode:screen}
.day{display:inline-block;border:3px solid #e9b020;border-radius:40px;padding:13px 36px;font-weight:700;font-size:32px;color:#ffd84a;background:#0b0b05}
h1{white-space:nowrap;font-size:104px;line-height:1.06;font-weight:800;letter-spacing:-2.5px;margin:28px 0 34px}
h1 b{color:#ffd21f;font-weight:800}
.board{margin:0 40px;border:7px solid #e9b020;border-radius:36px;background:linear-gradient(#06501a,#04701f 45%,#033a10);box-shadow:0 0 40px 6px #aadc1455,inset 0 0 0 4px #051006;padding:32px 26px}
.row{display:flex;justify-content:center;gap:26px}
.t{border-radius:24px;color:#0a0a0a;font-weight:800;display:flex;align-items:center;justify-content:center;box-shadow:0 7px 0 #0008}
.o,.f{width:150px;height:150px}
.o{font-size:88px;background:linear-gradient(#ffb52e,#ff8a0c)}
.f{font-size:96px;background:#fff6dc;border:5px dashed #111}
.lab{font-size:30px;font-weight:600;margin:18px 0 22px}
.g{flex-direction:column;width:256px;height:216px;font-size:112px;line-height:1;background:linear-gradient(#6af08e,#12d455)}
.g i{font-style:normal;font-size:44px;background:#0a0a0a;color:#ffd84a;border-radius:14px;padding:9px 20px;margin-top:10px}
.sub{font-size:33px;font-weight:600;line-height:1.35;margin-top:24px}
.foot{position:absolute;left:0;right:0;bottom:0;height:100px;background:linear-gradient(#ffd94a,#efa90f);color:#0a0a0a;font-weight:800;font-size:46px;display:flex;align-items:center;justify-content:center}
</style><div class=bg></div><div class=logo></div>
<div class=day>TODAY’S CHALLENGE · #@NUM@ · @DATE@</div>
<h1>You have <b>$10,000.</b><br>Which do you buy?</h1>
<div class=board>
<div class=row><div class="t o">?</div><div class="t o">?</div><div class="t o">?</div><div class="t f">@FREE@</div></div>
<div class=lab>3 mystery consonants, and @AN@ @FREE@ for free</div>
<div class=row>@SHOP@</div></div>
<div class=sub>Skip a vowel, get a free consonant instead.<br>It’s all fake money. Same letters for everyone.</div>
<div class=foot>PLAY FREE · VOWELUABLE.COM</div>"""

# One of each per day, so the wording doesn't repeat for weeks.
CAN_BUY_ALL = [
    "You can afford all three, but is it worth it?",
    "You could buy the lot. Would you?",
    "All three fit your budget. Smart shopping, or a trap?",
]
CANT_BUY_ALL = [
    "You can't afford all three. What's your move?",
    "Your budget won't stretch to all three. What gets left on the shelf?",
    "Something has to go back. Which one?",
]
ASKS = [
    "Tell us what you'd buy, then see how it plays out.",
    "Drop your shopping list in the comments, then play it.",
    "Big spender or bargain hunter? Tell us below, then try it.",
    "What's in your cart? Comment first, then put it to the test.",
    "Say it before you play it: what are you buying?",
]


def check_prices(board):
    """Refuses to advertise prices the live game no longer uses."""
    with open("index.html", encoding="utf-8") as f:
        m = re.search(r"const VOWEL_COSTS = \{([^}]*)\}", f.read())
    live = {k: float(v) for k, v in re.findall(r"([AEIOU]):\s*([\d.]+)", m.group(1))} if m else {}
    for (vowel, _), price in zip(board["slots"], board["prices"]):
        if live.get(vowel) != price:
            raise PostError(f"The price of {vowel} in index.html doesn't match scripts/common.py. "
                            "Add the new price era there first.")


def make_caption(day, board):
    hn = int(day.strftime("%Y%m%d"))
    n = day.toordinal()
    shop = ", ".join(f"{v} for {play_money(p)}" for (v, _), p in zip(board["slots"], board["prices"]))
    lines = CAN_BUY_ALL if sum(board["prices"]) <= 10 else CANT_BUY_ALL
    return (f"💰 Voweluable daily challenge #{display_game_number(hn)}\n\n"
            f"You have $10,000 in play money and a free {board['auto']}. "
            f"Today's shop: {shop}. {lines[n % len(lines)]}\n\n"
            f"{ASKS[n % len(ASKS)]} Free, no account needed, new letters at midnight: {LINK}\n\n"
            "#wordgame #wordpuzzle #dailypuzzle")


def make_picture(day, board):
    from PIL import Image
    if "Inter" not in subprocess.run(["fc-list", ":family=Inter"], capture_output=True, text=True).stdout:
        raise PostError("The Inter font is missing, so the picture would look wrong.")
    with open("banner.png", "rb") as f:
        logo = "data:image/png;base64," + base64.b64encode(f.read()).decode()
    shop = "".join(f'<div class="t g">{v}<i>{play_money(p)}</i></div>'
                   for (v, _), p in zip(board["slots"], board["prices"]))
    html = PAGE
    for key, value in {"NUM": display_game_number(int(day.strftime("%Y%m%d"))),
                       "DATE": f"{day:%a, %b} {day.day}".upper(), "FREE": board["auto"],
                       "AN": "a" if board["auto"] == "U" else "an", "SHOP": shop, "LOGO": logo}.items():
        html = html.replace(f"@{key}@", value)
    with tempfile.TemporaryDirectory() as tmp:
        page, shot = os.path.join(tmp, "p.html"), os.path.join(tmp, "p.png")
        with open(page, "w", encoding="utf-8") as f:
            f.write(html)
        # Chrome's window can be taller than its page area, so take extra and crop.
        r = subprocess.run(["google-chrome", "--headless", "--no-sandbox", "--hide-scrollbars",
                            "--force-device-scale-factor=1", "--window-size=1080,1600",
                            f"--screenshot={shot}", f"file://{page}"],
                           capture_output=True, text=True, timeout=120)
        if not os.path.exists(shot):
            raise PostError(f"Chrome could not make the picture: {r.stderr[-300:]}")
        img = Image.open(shot).convert("RGB")
    if img.width != 1080 or img.height < 1350:
        raise PostError(f"The picture came out the wrong size: {img.size}.")
    img = img.crop((0, 0, 1080, 1350))
    r, g, b = img.getpixel((20, 1345))
    if not (r > 200 and g > 140 and b < 90):
        raise PostError("The gold bar is missing from the bottom of the picture.")
    buf = io.BytesIO()
    img.save(buf, "PNG")
    return buf.getvalue()


def tag_name(day):
    return f"challenge/{display_game_number(int(day.strftime('%Y%m%d')))}"


def has_tag(day):
    r = tag_api(f"repos/{os.environ['GITHUB_REPOSITORY']}/git/ref/tags/{tag_name(day)}")
    if r.returncode and "404" not in r.stderr:
        raise PostError(f"Could not check whether {day} was already sent: {r.stderr.strip()}")
    return r.returncode == 0


def add_tag(day):
    """Marks the day as sent, so a post cancelled by hand isn't sent again. Keeps only recent tags."""
    repo = f"repos/{os.environ['GITHUB_REPOSITORY']}/git/refs"
    r = tag_api(repo, "-f", f"ref=refs/tags/{tag_name(day)}", "-f", f"sha={os.environ['GITHUB_SHA']}")
    if r.returncode:
        print(f"::warning::Could not mark the day as sent: {r.stderr.strip()}")
    tag_api("-X", "DELETE", f"{repo}/tags/{tag_name(day - datetime.timedelta(days=2))}")


def on_page(page_id, token, day):
    mark = f"daily challenge #{display_game_number(int(day.strftime('%Y%m%d')))}"
    for edge, where in (("scheduled_posts", "already scheduled"), ("posts", "already posted")):
        rows = call(f"{page_id}/{edge}", token, {"fields": "message", "limit": 50})["data"]
        if any(mark in r.get("message", "") for r in rows):
            return where
    return None


def send(page_id, token, image, caption, when):
    """Schedules the photo, or publishes it now when `when` is None."""
    fields = {"caption": caption}
    if when:
        fields.update(published="false", unpublished_content_type="SCHEDULED",
                      scheduled_publish_time=str(int(when.timestamp())))
    boundary = uuid.uuid4().hex
    body = "".join(f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'
                   for k, v in fields.items()).encode()
    body += (f'--{boundary}\r\nContent-Disposition: form-data; name="source"; filename="challenge.png"\r\n'
             "Content-Type: image/png\r\n\r\n").encode() + image + f"\r\n--{boundary}--\r\n".encode()
    # No retry here: a timed-out upload may have gone through. The next run
    # retries, after checking the Page.
    return call(f"{page_id}/photos", token, body=body,
                content_type=f"multipart/form-data; boundary={boundary}")


def make(day):
    board = derive_board(int(day.strftime("%Y%m%d")))
    check_prices(board)
    image, caption = make_picture(day, board), make_caption(day, board)
    os.makedirs(OUT, exist_ok=True)
    with open(f"{OUT}/{day}.png", "wb") as f:
        f.write(image)
    with open(f"{OUT}/{day}.txt", "w", encoding="utf-8") as f:
        f.write(caption + "\n")
    return image, caption


def handle(day, mode, page_id, token, now):
    when = datetime.datetime.combine(day, POST_AT, ET)
    where = "already sent" if has_tag(day) else on_page(page_id, token, day)
    if mode == "check":
        _, caption = make(day)
        print(f"{day}: {where or 'ready to schedule for 7 PM Eastern'}. Nothing was posted.\n\n{caption}\n")
        return
    if where:
        print(f"{day}: {where}. Skipping.")
        return
    if now > datetime.datetime.combine(day, LAST_CALL, ET):
        print(f"{day}: too late in the evening, so this day is skipped.")
        return
    if when - now < MIN_LEAD:
        when = None
    image, caption = make(day)
    result = send(page_id, token, image, caption, when)
    if not result.get("id"):
        raise PostError(f"Facebook gave an unclear answer: {json.dumps(result)}")
    add_tag(day)
    print(f"{day}: " + ("handed to Facebook for 7 PM Eastern" if when else "posted now, because the job ran late")
          + f" (photo {result['id']}).")
    if when and not on_page(page_id, token, day):
        print("::warning::Facebook accepted it but doesn't list it yet. Check Meta Business Suite > Planner.")


def run(mode, token, now=None):
    """Handles today and tomorrow; a problem with one doesn't stop the other."""
    if not token:
        raise PostError("The FB_PAGE_TOKEN secret is missing.")
    now, ok = now or datetime.datetime.now(ET), True
    page = get_page(token)
    print(f"Connected to Page: {page['name']}")
    for day in (now.date(), now.date() + datetime.timedelta(days=1)):
        try:
            handle(day, mode, page["id"], token, now)
        except PostError as e:
            ok = False
            print(f"::error::{day}: {e}")
    return ok


if __name__ == "__main__":
    args = sys.argv[1:] or ["check"]
    try:
        if args[0] == "make" and len(args) == 2:
            print(make(datetime.date.fromisoformat(args[1]))[1])
        elif args in (["check"], ["schedule"]):
            sys.exit(0 if run(args[0], os.environ.get("FB_PAGE_TOKEN", "").strip()) else 1)
        else:
            sys.exit(__doc__)
    except PostError as e:
        print(f"::error::{e}")
        sys.exit(1)
