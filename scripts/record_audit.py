#!/usr/bin/env python3
"""Checks a day's winning score word by word, before a record is announced.

Rebuilds the board from the hand number, then checks every saved word and
recomputes the score. Reads the champion_audit view (sql/champion_audit.sql).

Usage: record_audit.py    re-check every record ever set; changes nothing

A pass means the words, letters, prices and points all add up. It cannot prove
who typed the words, because the game runs in the player's browser.
"""
import os, sys, datetime, urllib.error

sys.path.insert(0, os.path.dirname(__file__))
from common import PTS, TATER_RULE_HN, derive_board, hn_to_date, load_dictionary, play_money, sb_get

BUDGET = 10      # thousands, like every stored amount
MAX_WORDS = 90   # 180-second round: more than this is under 2 seconds a word
FIELDS = ("hand_number,name,combined_score,word_points,cash_bonus_points,"
          "leftover_cash,words_found,tile_emojis,rules_version,created_at")


class AuditUnavailable(Exception):
    pass


def fetch_winners(hn=None):
    where = f"&hand_number=eq.{hn}" if hn else ""
    try:
        return sb_get(f"champion_audit?select={FIELDS}{where}&order=hand_number.asc")
    except urllib.error.HTTPError as e:
        raise AuditUnavailable(f"Supabase would not return the winning words (HTTP {e.code}). "
                               "Has sql/champion_audit.sql been run?")
    except OSError as e:
        raise AuditUnavailable(f"Could not reach Supabase: {e}")


def cash_bonus(leftover):
    """Same rule as cashBonusPoints() in index.html."""
    tier = min(int(leftover), 5)
    return (PTS[tier] + 1) // 2 if tier >= 3 else 0


def builds(board):
    """Every affordable set of tiles: (letters, leftover cash, emoji pattern)."""
    fixed = {c.lower() for c in board["base"]} | {board["auto"].lower()}
    for pick in range(8):
        bought = [bool(pick >> i & 1) for i in range(3)]
        spent = sum(p for p, b in zip(board["prices"], bought) if b)
        if spent <= BUDGET:
            letters = fixed | {(v if b else c).lower() for (v, c), b in zip(board["slots"], bought)}
            yield letters, BUDGET - spent, "🟧🟧🟧⬜" + "".join("🟩" if b else "🟧" for b in bought)


def audit(row, dictionary):
    """Problems found with one saved score; an empty list means it checks out."""
    hn, problems = int(row["hand_number"]), []
    words = [str(w["word"] if isinstance(w, dict) else w).lower() for w in row["words_found"] or []]
    if not words:
        return ["no words were saved with this score"]

    repeats = sorted({w for w in words if words.count(w) > 1})
    if repeats:
        problems.append("counted more than once: " + ", ".join(repeats))
    unknown = sorted(set(words) - dictionary)
    if unknown:
        problems.append("not playable dictionary words: " + ", ".join(unknown))
    if len(words) > MAX_WORDS:
        problems.append(f"{len(words)} words is too many for a 3-minute round")

    leftover = float(row["leftover_cash"])
    matching = [b for b in builds(derive_board(hn))
                if abs(b[1] - leftover) < 0.005 and row.get("tile_emojis") in (None, "", b[2])]
    if not matching:
        problems.append(f"the tiles and {play_money(leftover)} left over don't match any allowed purchase")
    else:
        misfits = min(([w for w in words if not set(w) <= b[0]] for b in matching), key=len)
        if misfits:
            problems.append("can't be spelled with the tiles: " + ", ".join(misfits))

    points = sum(PTS.get(len(w), 0) for w in words)
    bonus = cash_bonus(leftover)
    for label, saved, right in (("word points", row["word_points"], points),
                                ("cash bonus", row["cash_bonus_points"], bonus),
                                ("score", row["combined_score"], points + bonus)):
        if abs(float(saved) - right) > 0.005:
            problems.append(f"saved {label} is {float(saved):g} but should be {right}")

    if hn >= TATER_RULE_HN and row.get("rules_version") not in (None, 2):
        problems.append("played on an outdated version of the game")
    # The game day follows the player's own clock, so allow every time zone
    # (UTC+14 to UTC-12) plus a round that starts just before midnight.
    saved_at = datetime.datetime.fromisoformat(row["created_at"])
    day = datetime.datetime.combine(hn_to_date(hn), datetime.time(), datetime.timezone.utc)
    if not day - datetime.timedelta(hours=14) <= saved_at <= day + datetime.timedelta(hours=36, minutes=15):
        problems.append(f"saved at {saved_at:%Y-%m-%d %H:%M} UTC, not on game day")
    return problems


def audit_day(hn):
    """(winning score, word count, problems) for a finished day."""
    rows = fetch_winners(hn)
    if not rows:
        raise AuditUnavailable(f"Supabase has no winning score for {hn}.")
    dictionary = set(load_dictionary())
    problems = [p for r in rows for p in audit(r, dictionary)]
    return round(rows[0]["combined_score"]), len(rows[0]["words_found"] or []), problems


def main():
    try:
        rows = fetch_winners()
    except AuditUnavailable as e:
        print(f"::error::{e}")
        return 1
    dictionary, best, failed = set(load_dictionary()), 0, 0
    for r in rows:
        if r["combined_score"] <= best:
            continue
        best = r["combined_score"]
        problems = audit(r, dictionary)
        failed += bool(problems)
        print(f"{r['hand_number']}  {r['name']}  {best:g} pts, {len(r['words_found'] or [])} words: "
              + ("FAILED - " + "; ".join(problems) if problems else "checks out"))
    if failed:
        print(f"::error::{failed} past record(s) did not check out. Details are above.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
