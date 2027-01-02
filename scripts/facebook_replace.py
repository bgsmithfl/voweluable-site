#!/usr/bin/env python3
"""One-time swap: three posts waiting on Facebook still say $10 instead of $10,000.

Usage: facebook_replace.py [check | replace]
  check    find the three waiting posts and say what would happen; changes nothing (default)
  replace  take each old one off Facebook, then hand over the remade version

An old post is removed only while it is still waiting, and its replacement is
sent only after Facebook stops listing the old one, so none can appear twice.
Running it again is safe: a post that was already swapped is left alone.
"""
import datetime, os, sys, time
from zoneinfo import ZoneInfo

sys.path.insert(0, os.path.dirname(__file__))
import facebook_daily as daily
import facebook_reel as reel
from facebook_post import PostError, call, get_page

ET = ZoneInfo("America/New_York")
SAFETY = datetime.timedelta(minutes=45)      # too close to publishing to swap
OLD_REELS = {"2027-01-02-1700": "1681779506767691", "2027-01-04-1700": "4404400363027000"}
OLD_DAY, OLD_PHOTO = datetime.date(2027, 1, 2), "122141562531438234"


def lookup(object_id, token, fields):
    """The object, or None when Facebook no longer has it."""
    try:
        return call(object_id, token, {"fields": fields})
    except PostError as e:
        if "(code 100)" in str(e) or "(code 10)" in str(e):
            return None
        raise


def remove(object_id, token):
    if not call(object_id, token, method="DELETE").get("success"):
        raise PostError(f"Facebook did not confirm removing {object_id}.")


def wait_gone(find):
    for _ in range(12):
        if not find():
            return
        time.sleep(5)
    raise PostError("Facebook still lists the old post, so its replacement was not sent.")


def old_reel(name, page_id, token, now):
    """The waiting Reel's id, or None if it was already swapped."""
    when = datetime.datetime.strptime(name, "%Y-%m-%d-%H%M").replace(tzinfo=ET)
    video = lookup(OLD_REELS[name], token, "description,status")
    if not video:
        print(f"{name}: the old Reel is already gone.")
        return None
    with open(f"reels/{name}.txt", encoding="utf-8") as f:
        if reel.fingerprint(video.get("description")) != reel.fingerprint(f.read()):
            raise PostError(f"{name}: Facebook's video {OLD_REELS[name]} has a different caption. Left alone.")
    state = video.get("status", {}).get("publishing_phase", {}).get("publish_status")
    if state != "scheduled" or when - now < SAFETY:
        raise PostError(f"{name}: the old Reel is '{state}' or about to publish. Left alone.")
    print(f"{name}: the old Reel is waiting on Facebook.")
    return OLD_REELS[name]


def old_picture_posts(page_id, token):
    mark = f"daily challenge #{daily.display_game_number(int(OLD_DAY.strftime('%Y%m%d')))}"
    rows = call(f"{page_id}/scheduled_posts", token, {"fields": "message", "limit": 50})["data"]
    return [r for r in rows if mark in r.get("message", "") and "$10 in" in r["message"]]


def old_picture(page_id, token, now):
    """Ids to remove for the waiting picture; empty if it was already swapped."""
    posts = old_picture_posts(page_id, token)
    photo = lookup(OLD_PHOTO, token, "name")
    if photo and "$10 in" not in photo.get("name", ""):
        raise PostError(f"Facebook's photo {OLD_PHOTO} has a different caption. Left alone.")
    print(f"Picture for {OLD_DAY}: {len(posts)} waiting post(s) listed; old photo "
          + ("found." if photo else "not found."))
    if not posts and not photo:
        return []
    if datetime.datetime.combine(OLD_DAY, daily.POST_AT, ET) - now < SAFETY:
        raise PostError("The picture is about to publish or already has. Left alone.")
    return [p["id"] for p in posts] + ([OLD_PHOTO] if photo else [])


def run(mode, token, now=None):
    if not token:
        raise PostError("The FB_PAGE_TOKEN secret is missing.")
    now, ok = now or datetime.datetime.now(ET), True
    page_id = get_page(token)["id"]
    for name in OLD_REELS:
        try:
            video_id = old_reel(name, page_id, token, now)
            if video_id and mode == "replace":
                with open(f"reels/{name}.txt", encoding="utf-8") as f:
                    caption = f.read()
                remove(video_id, token)
                wait_gone(lambda: lookup(video_id, token, "id") or reel.on_page(page_id, token, caption))
                reel.release(name)
        except PostError as e:
            ok = False
            print(f"::error::{e}")
    try:
        ids = old_picture(page_id, token, now)
        if ids and mode == "replace":
            for object_id in ids:
                # Removing the post can take the photo with it, so look again first.
                if object_id != OLD_PHOTO or lookup(OLD_PHOTO, token, "id"):
                    remove(object_id, token)
            wait_gone(lambda: old_picture_posts(page_id, token) or lookup(OLD_PHOTO, token, "id"))
            daily.tag_api("-X", "DELETE", f"repos/{os.environ['GITHUB_REPOSITORY']}/git/refs/tags/{daily.tag_name(OLD_DAY)}")
    except PostError as e:
        ok = False
        print(f"::error::{e}")
    # The usual scripts send whatever has no "sent" tag, and skip the rest.
    ok = reel.run("schedule" if mode == "replace" else "check", token) and ok
    return daily.run("schedule" if mode == "replace" else "check", token) and ok


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "check"
    if mode not in ("check", "replace"):
        sys.exit(__doc__)
    try:
        sys.exit(0 if run(mode, os.environ.get("FB_PAGE_TOKEN", "").strip()) else 1)
    except PostError as e:
        print(f"::error::{e}")
        sys.exit(1)
