"""Colours of the diff viewer's rows from `tmux capture-pane -p -e` on stdin.

Usage: python3 -I diff_cells.py <opentui.nvim checkout> <default bg r,g,b>
Prints the foreground of the add (+), remove (-) and hunk (@@) rows, the lowest contrast of every
text cell inside the window and its legend, and exits 1 when two of the three diff colours are the
same or any cell is under 4.5:1.
"""
import importlib.util, sys

spec = importlib.util.spec_from_file_location("cells", sys.argv[1] + "/tests/live/cells.py")
cells = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cells)
text = sys.stdin.read()
bg = tuple(int(x) for x in sys.argv[2].split(","))
rows = cells.parse(text)
found = {}
for r in rows:
    line = "".join(c[0] for c in r)
    for key, marker in (("add", "+ADDED"), ("remove", "-line 37"), ("hunk", "@@ -18")):
        i = line.find(marker)
        if i >= 0 and key not in found:
            ch = r[i]
            found[key] = (ch[1], ch[2] or bg)
bad = False
for key in ("add", "remove", "hunk") if "--dialog" not in sys.argv else ():
    if key not in found or found[key][0] is None:
        print(f"{key}: not found on screen"); bad = True; continue
    fg, b = found[key]
    c = cells.cr(fg, b)
    print(f"{key}: fg {fg} contrast {c:.2f}")
    bad = bad or c < 4.5
fgs = [found[k][0] for k in found]
if len(set(fgs)) < len(fgs) and "--dialog" not in sys.argv:
    print("add, remove and hunk are not all distinct"); bad = True
def title_colour(text, danger, dialog):
    """The window title is drawn by Neovim (a float title): a discard confirm must be in the danger colour,
    the plain window must not. Returns an error line or None."""
    want = "Confirm" if dialog else "Git diff"
    for r in rows:
        line = "".join(c[0] for c in r)
        i = line.find(want)
        if i >= 0 and "\u256d" in line:
            fg = r[i][1]
            if dialog and tuple(fg or ()) != danger:
                return f"title {want!r} is {fg}, expected the danger colour {danger}"
            if not dialog and tuple(fg or ()) == danger:
                return f"title {want!r} is in the danger colour outside a confirm"
            print(f"title {want!r}: fg {fg}" + (" (danger)" if dialog else ""))
            return None
    return f"title {want!r} not on screen"


def window_cells(text, default_bg):
    """Like cells.check, but only the cells right of the window's own left border: Neovim's number
    column and other buffers behind a smaller float are not the viewer's colours."""
    worst = {"body": (99, None), "legend": (99, None)}
    for r in cells.parse(text):
        line = "".join(c[0] for c in r)
        starts = [line.find(m) for m in "\u2502\u256d\u2570" if line.find(m) >= 0]
        if not starts:
            continue
        legend = "\u2570" in line and ("close" in line or "cancel" in line)
        if "\u256d" in line:  # the title is drawn by the core's window chrome, reported but not judged here
            title = "".join(c[0] for c in r).strip()
            for ch, fg, b, _bold, rev in r[line.find("\u256d"):]:
                if ch.strip() and ch not in "\u2500\u256d\u256e" and fg is not None and "title" not in worst:
                    worst["title"] = (cells.cr(fg, b or default_bg), (ch, fg, b or default_bg))
            continue
        for ch, fg, b, _bold, rev in r[min(starts):]:
            if not ch.strip() or ch in "\u2502\u256d\u256e\u2570\u256f\u2500" or fg is None:
                continue
            bgc = b or default_bg
            if rev:
                fg, bgc = bgc, fg
            c = cells.cr(fg, bgc)
            k = "legend" if legend else "body"
            if c < worst[k][0]:
                worst[k] = (c, (ch, fg, bgc))
    return worst


if "--danger" in sys.argv:
    d = tuple(int(x) for x in sys.argv[sys.argv.index("--danger") + 1].split(","))
    err = title_colour(text, d, "--dialog" in sys.argv)
    if err:
        print(err)
        bad = True
w = window_cells(text, bg)
for k, (c, at) in w.items():
    print(f"{k}: min contrast {c:.2f} at {at}" + ("  (core chrome, informational)" if k == "title" else ""))
    bad = bad or (c < 4.5 and k != "title")
sys.exit(1 if bad else 0)
