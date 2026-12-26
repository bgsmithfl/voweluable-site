#!/usr/bin/env python3
"""Posts yesterday's champion card + caption to the Voweluable Facebook Page.

Usage: facebook_post.py [check | post | post-record]
  check        test the token and show the caption; posts nothing (default)
  post         post, unless the day is a new record (held for the audit)
  post-record  post a record card once the audit is done

Safe to run repeatedly: it reads the Page's recent posts first and skips a day
that is already there, including one posted by hand with the archive link.
Needs FB_PAGE_TOKEN, a Page access token for the Voweluable Page.
"""
import os, sys, json, uuid, datetime, urllib.error, urllib.parse, urllib.request
from zoneinfo import ZoneInfo

GRAPH = "https://graph.facebook.com/v26.0"
AUDIT_MARK = "COMMISSIONER:"   # line daily_champion.py adds to record posts


class PostError(Exception):
    pass


def call(path, token, params=None, body=None, content_type=None):
    url = f"{GRAPH}/{path}"
    if params:
        url += "?" + urllib.parse.urlencode(params)
    headers = {"Authorization": f"Bearer {token}"}
    if content_type:
        headers["Content-Type"] = content_type
    req = urllib.request.Request(url, data=body, headers=headers)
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

    if mode == "check":
        state = ("already on the Page" if posted
                 else "a new record, held until you check it" if is_record
                 else "ready to post")
        print(f"Card for {hn}: {state}. Nothing was posted.\n\n{caption}")
    elif posted:
        print(f"{hn} is already on the Page. Skipping.")
    elif is_record and mode != "post-record":
        raise PostError(f"{hn} is a NEW RECORD, so it was not posted. Audit the words, "
                        "then run this workflow with 'Post a record I have checked'.")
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
