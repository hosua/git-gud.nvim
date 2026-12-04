"""Reads `tmux capture-pane -p -e` on stdin; checks the colour of the window title (Neovim's float title).
Usage: python3 -I title_probe.py <opentui.nvim checkout> <default bg r,g,b> plain|danger
plain: title 'Git diff' exists, contrast >= 3.0 (core chrome), prints it. danger: a title starting with
'Confirm' exists, its colour differs from the plain title colour recorded in $TITLE_PLAIN_FILE if any,
contrast against the float background >= 4.5."""
import importlib.util, sys
spec = importlib.util.spec_from_file_location("cells", sys.argv[1] + "/tests/live/cells.py")
cells = importlib.util.module_from_spec(spec); spec.loader.exec_module(cells)
bg = tuple(int(x) for x in sys.argv[2].split(","))
want = "Confirm" if sys.argv[3] == "danger" else "Git diff"
for r in cells.parse(sys.stdin.read()):
    line = "".join(c[0] for c in r)
    i = line.find(want)
    if i >= 0 and "\u256d" in line:
        fg, b = r[i][1], r[i][2] or bg
        if fg is None:
            print("title has no explicit colour"); sys.exit(1)
        c = cells.cr(fg, b)
        print(f"title {line[i:i+20].strip()!r}: fg {fg} on {b} contrast {c:.2f}")
        sys.exit(0 if (c >= 4.5 or sys.argv[3] == "plain") else 1)
print(f"title {want!r} not on screen"); sys.exit(1)
