#!/usr/bin/env python3
"""Posts yesterday's champion card + caption to the Voweluable Facebook Page.

Usage: facebook_post.py [check | post | post-record]
  check        test the token and show the caption; posts nothing (default)
  post         post; a new record must first pass the word-by-word audit
  post-record  post a record the audit held, once you have looked at it

Safe to run repeatedly: it reads the Page's recent posts first and skips a day
that is already there, including one posted by hand with the archive link.
Needs FB_PAGE_TOKEN, a Page access token for the Voweluable Page.
"""
import os, sys, json, uuid, datetime, urllib.error, urllib.parse, urllib.request
from zoneinfo import ZoneInfo

sys.path.insert(0, os.path.dirname(__file__))

GRAPH = "https://graph.facebook.com/v26.0"
AUDIT_MARK = "COMMISSIONER:"   # line daily_champion.py adds to record posts


class PostError(Exception):
    pass


def call(path, token, params=None, body=None, content_type=None, method=None):
    url = f"{GRAPH}/{path}"
    if params:
        url += "?" + urllib.parse.urlencode(params)
    headers = {"Authorization": f"Bearer {token}"}
    if content_type:
        headers["Content-Type"] = content_type
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        try:
            err = json.loads(e.read())["error"]
            detail = f"{err.get('message')} (code {err.get('code')})"
        except (ValueError, KeyError, TypeError):
            detail = f"HTTP {e.code}"
        raise PostError(f"Facebook said: {detail}")
    except OSError as e:
        raise PostError(f"Could not reach Facebook: {e}")


def get_page(token):
    """The Page this token belongs to. Refuses any Page but Voweluable."""
    me = call("me", token, {"fields": "id,name"})
    if "voweluable" not in me["name"].lower():
        raise PostError("FB_PAGE_TOKEN is not for the Voweluable Page. Copy the "
                        "access_token listed beside Voweluable in me/accounts.")
    return me


def token_expiry(token):
    """Expiry as text, or None when Facebook won't say."""
    try:
        data = call("debug_token", token, {"input_token": token})["data"]
        exp = data["expires_at"]
    except (PostError, KeyError):
        return None
    if exp == 0:
        return "never"
    return datetime.datetime.fromtimestamp(exp, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")


def already_posted(page_id, token, hn):
    posts = call(f"{page_id}/posts", token, {"fields": "message", "limit": 25})
    return any(f"archive/{hn}.html" in p.get("message", "") for p in posts["data"])


def publish(page_id, token, image, caption):
    boundary = uuid.uuid4().hex
    body = (
        f'--{boundary}\r\nContent-Disposition: form-data; name="caption"\r\n\r\n{caption}\r\n'
        f'--{boundary}\r\nContent-Disposition: form-data; name="source"; filename="champion.png"\r\n'
        "Content-Type: image/png\r\n\r\n"
    ).encode() + image + f"\r\n--{boundary}--\r\n".encode()
    # No retry here: a timed-out upload may still have gone through. The second
    # nightly run retries, after checking the Page.
    return call(f"{page_id}/photos", token, body=body,
                content_type=f"multipart/form-data; boundary={boundary}")


def record_problem(hn, caption):
    """Why a record can't be announced yet, or None when it checks out."""
    # Imported here so ordinary days don't depend on Supabase at all.
    try:
        import record_audit
        score, count, problems = record_audit.audit_day(int(hn))
    except Exception as e:   # any surprise must hold the record, never post it
        return f"The check could not run: {e or type(e).__name__}"
    if f"{score:,} points" not in caption:
        problems.append(f"the card doesn't show the saved winning score of {score:,}")
    if problems:
        return "The check found: " + "; ".join(problems)
    print(f"Record check passed: {count} words and {score:,} points all add up.")
    return None


def run(mode, token, today=None):
    if not token:
        if mode == "post":
            print("::notice::FB_PAGE_TOKEN is not set up yet, so nothing was posted.")
            return
        raise PostError("The FB_PAGE_TOKEN secret is missing.")

    page = get_page(token)
    print(f"Connected to Page: {page['name']}")
    if mode == "check":
        expiry = token_expiry(token)
        print(f"Token expires: {expiry or 'unknown (Facebook did not say)'}")
        if expiry not in (None, "never"):
            raise PostError(f"This token stops working on {expiry}. Use the "
                            "never-expiring Page token instead.")

    today = today or datetime.datetime.now(ZoneInfo("America/New_York")).date()
    hn = (today - datetime.timedelta(days=1)).strftime("%Y%m%d")
    card, text = f"output/{hn}/champion.png", f"output/{hn}/post.txt"
    if not (os.path.exists(card) and os.path.exists(text)):
        print(f"No champion card for {hn}, so there is nothing to post.")
        return

    with open(text, encoding="utf-8") as f:
        paras = f.read().strip().split("\n\n")
    is_record = any(AUDIT_MARK in p for p in paras)
    caption = "\n\n".join(p for p in paras if AUDIT_MARK not in p)
    posted = already_posted(page["id"], token, hn)

    problem = None
    if is_record and mode != "post-record" and not posted:
        problem = record_problem(hn, caption)

    if mode == "check":
        state = ("already on the Page" if posted
                 else f"a new record, held. {problem}" if problem
                 else "ready to post")
        print(f"Card for {hn}: {state}. Nothing was posted.\n\n{caption}")
    elif posted:
        print(f"{hn} is already on the Page. Skipping.")
    elif problem:
        raise PostError(f"{hn} is a NEW RECORD and was not posted. {problem}. If the score is "
                        "fine, run this workflow with 'Post a record I have checked'.")
    else:
        result = publish(page["id"], token, open(card, "rb").read(), caption)
        print(f"Posted: https://www.facebook.com/{result.get('post_id', result['id'])}")


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "check"
    if mode not in ("check", "post", "post-record"):
        sys.exit(__doc__)
    try:
        run(mode, os.environ.get("FB_PAGE_TOKEN", "").strip())
    except PostError as e:
        print(f"::error::{e}")
        sys.exit(1)
