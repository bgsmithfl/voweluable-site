#!/usr/bin/env python3
"""Schedules the Reels in reels/ on the Voweluable Facebook Page.

Each Reel is two files named for its Eastern publish time:
  reels/2026-12-27-1700.mp4   the video (vertical, 3 to 90 seconds)
  reels/2026-12-27-1700.txt   the caption
Facebook holds the Reel and publishes it at that time.

Usage: facebook_reel.py [check | schedule]
  check      say what would happen; uploads nothing (default)
  schedule   hand every waiting Reel to Facebook

A Reel is never scheduled twice: a git tag (reel/<name>) is created just before
Facebook is told to schedule it, and the Page's own published and scheduled
posts are searched for the same caption first.
"""
import os, re, sys, glob, json, time, datetime, subprocess, urllib.error, urllib.parse, urllib.request
from zoneinfo import ZoneInfo

sys.path.insert(0, os.path.dirname(__file__))
from facebook_post import PostError, call, get_page

ET = ZoneInfo("America/New_York")
MIN_LEAD = datetime.timedelta(minutes=20)   # Facebook needs 10, plus upload time
MAX_LEAD = datetime.timedelta(days=29)


def tag_api(*args):
    return subprocess.run(["gh", "api", *args], capture_output=True, text=True)


def is_claimed(name):
    r = tag_api(f"repos/{os.environ['GITHUB_REPOSITORY']}/git/ref/tags/reel/{name}")
    if r.returncode and "404" not in r.stderr:
        raise PostError(f"Could not check whether {name} was already scheduled: {r.stderr.strip()}")
    return r.returncode == 0


def claim(name):
    """Creates the tag. GitHub refuses a second one, so only one run can win."""
    r = tag_api(f"repos/{os.environ['GITHUB_REPOSITORY']}/git/refs",
                "-f", f"ref=refs/tags/reel/{name}", "-f", f"sha={os.environ['GITHUB_SHA']}")
    if r.returncode:
        raise PostError(f"Could not mark {name} as scheduled, so it was not sent: {r.stderr.strip()}")


def release(name):
    tag_api("-X", "DELETE", f"repos/{os.environ['GITHUB_REPOSITORY']}/git/refs/tags/reel/{name}")


def fingerprint(text):
    return re.sub(r"[^a-z0-9]", "", (text or "").lower())[:60]


def on_page(page_id, token, caption):
    """Where the same caption already is on the Page, or None."""
    for edge, field, where in (("scheduled_posts", "message", "already scheduled"),
                               ("posts", "message", "already posted"),
                               ("videos", "description", "already uploaded")):
        rows = call(f"{page_id}/{edge}", token, {"fields": field, "limit": 50})["data"]
        if any(fingerprint(r.get(field)) == fingerprint(caption) for r in rows):
            return where
    return None


def upload(video_id, token, path):
    with open(path, "rb") as f:
        data = f.read()
    req = urllib.request.Request(
        f"https://rupload.facebook.com/video-upload/v26.0/{video_id}", data=data,
        headers={"Authorization": f"OAuth {token}", "offset": "0", "file_size": str(len(data)),
                 "Content-Type": "application/octet-stream"})
    try:
        with urllib.request.urlopen(req, timeout=300) as r:
            ok = json.loads(r.read()).get("success")
    except urllib.error.HTTPError as e:
        raise PostError(f"Facebook refused the video (HTTP {e.code}): {e.read()[:300].decode(errors='replace')}")
    except OSError as e:
        raise PostError(f"The video upload failed: {e}")
    if not ok:
        raise PostError("Facebook did not accept the video.")


def form(page_id, token, **fields):
    return call(f"{page_id}/video_reels", token, body=urllib.parse.urlencode(fields).encode(),
                content_type="application/x-www-form-urlencoded")


def confirm(video_id, token, tries=20, wait=10):
    """Waits for Facebook to finish processing. Returns the last status seen."""
    status = {}
    for i in range(tries):
        if i:
            time.sleep(wait)
        status = call(video_id, token, {"fields": "status"}).get("status", {})
        if status.get("video_status") in ("error", "upload_failed", "expired"):
            raise PostError(f"Facebook could not process the video: {json.dumps(status)}")
        if status.get("publishing_phase", {}).get("publish_status") in ("scheduled", "published"):
            break
    return status


def schedule(name, video, caption, when, page_id, token):
    video_id = form(page_id, token, upload_phase="start")["video_id"]
    upload(video_id, token, video)
    claim(name)
    try:
        done = form(page_id, token, upload_phase="finish", video_id=video_id, video_state="SCHEDULED",
                    scheduled_publish_time=int(when.timestamp()), description=caption)
    except PostError as e:
        # Only a clear refusal frees the name for another try. After a timeout or
        # a Facebook server error the Reel may be scheduled, so the tag stays and a person must look.
        if str(e).startswith("Facebook said") and not re.search(r"HTTP 5|\(code [12]\)", str(e)):
            release(name)
            raise
        raise PostError(f"{e} The Reel may or may not be scheduled. Look in Meta Business Suite; "
                        f"if it is not there, delete the tag reel/{name} and run this again.")
    if not done.get("success"):
        raise PostError(f"Facebook gave an unclear answer: {json.dumps(done)}. Look in Meta Business Suite.")
    state = confirm(video_id, token).get("publishing_phase", {}).get("publish_status")
    print(f"{name}: handed to Facebook for {when:%A %B %d at %I:%M %p} Eastern (video {video_id}). "
          + (f"Facebook lists it as {state}." if state else "Facebook has not confirmed it yet."))


def handle(video, mode, page_id, token, now):
    name = os.path.basename(video)[:-4]
    try:
        when = datetime.datetime.strptime(name, "%Y-%m-%d-%H%M").replace(tzinfo=ET)
    except ValueError:
        raise PostError(f"{name}.mp4 must be named like 2026-12-27-1700.mp4 (Eastern time).")
    if is_claimed(name):
        print(f"{name}: already handed to Facebook. Skipping.")
        return
    try:
        with open(video[:-4] + ".txt", encoding="utf-8") as f:
            caption = f.read().strip()
    except FileNotFoundError:
        caption = ""
    if not caption:
        raise PostError(f"{name} has no caption. Add reels/{name}.txt.")
    where = on_page(page_id, token, caption)
    if where:
        print(f"{name}: a post with this caption is {where} on the Page. Skipping.")
        return
    if when - now < MIN_LEAD:
        raise PostError(f"{name} was not scheduled: its time has passed or is under 20 minutes away. "
                        "Rename both files to a later time.")
    if when - now > MAX_LEAD:
        print(f"{name}: too early, because Facebook only takes Reels 29 days ahead. Run this again later.")
        return
    if mode == "check":
        print(f"{name}: ready to schedule for {when:%A %B %d at %I:%M %p} Eastern.\n\n{caption}\n")
        return
    schedule(name, video, caption, when, page_id, token)


def run(mode, token, now=None):
    """Handles every Reel; one bad Reel doesn't stop the others."""
    if not token:
        raise PostError("The FB_PAGE_TOKEN secret is missing.")
    now = now or datetime.datetime.now(ET)
    videos = sorted(glob.glob("reels/*.mp4"))
    if not videos:
        print("No Reels are waiting.")
        return True
    page, ok = get_page(token), True
    print(f"Connected to Page: {page['name']}")
    for video in videos:
        try:
            handle(video, mode, page["id"], token, now)
        except PostError as e:
            ok = False
            print(f"::error::{e}")
    return ok


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "check"
    if mode not in ("check", "schedule"):
        sys.exit(__doc__)
    try:
        sys.exit(0 if run(mode, os.environ.get("FB_PAGE_TOKEN", "").strip()) else 1)
    except PostError as e:
        print(f"::error::{e}")
        sys.exit(1)
