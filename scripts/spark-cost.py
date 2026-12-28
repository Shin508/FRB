"""Planning model for SchoolStore. No network, credentials or emulator required."""
from math import ceil

# sessions, inbox opens, inbox rows, board opens, board rows, mark-read writes
profiles = {"Leggero": (1, 0, 0, 0, 0, 0), "Ordinario": (2, 1, 2, 0.5, 6, 1),
            "Intenso": (5, 2, 8, 3, 15, 2)}


def estimate(users, level):
    sessions, inbox, notices, boards, posts, marked = profiles[level]
    # One cold open: two server gets, two listener snapshots.
    # Return from background: two reattachments with no profile changes.
    reads = users * (4 + 2 * (sessions - 1))
    # One unread aggregate when opening School. Mark-read updates the row in memory.
    reads += users * (inbox * (max(notices, 1) + 2) + 2 * marked + (3 if inbox else 0))
    reads += ceil(users * boards) * (max(posts, 1) + 2)
    # Owner: one session, pending listener, four pages and one statistics request.
    reads += 4 + 3 + 4 * (26 + 2) + 3 * 3 + 21 * (2 + ceil(users / 1000))
    # Ten daily decisions: transaction, dependent reads, pending listener,
    # directory reload, target refresh. Reserve 50 reads per decision.
    return reads + 10 * 50, users * marked + 10 * 3


if __name__ == "__main__":
    for n in (100, 500, 1000, 1500, 2000):
        print("|", n, "|", " | ".join(f"{r} / {w}" for r, w in
              (estimate(n, level) for level in profiles)), "|")
