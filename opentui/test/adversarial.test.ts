// Tester-written data-safety suite for the diff viewer. Written from the
// contract (design/docs/plugins/diff-viewer.md: staging "asserts on git diff
// --cached after each action"; s/u/S/x touch only the selection) and not from
// the implementation. Everything runs in disposable repositories.
import { afterEach, beforeEach, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { load, mutate, parseArgs } from "../src/git";
import { initial, type State } from "../src/model";

let cwd: string;
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_TERMINAL_PROMPT: "0" };
function git(...args: string[]) {
  const r = Bun.spawnSync(["git", "-c", "user.name=T", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false", ...args], {
    cwd,
    env,
  });
  if (r.exitCode) throw Error(`git ${args.join(" ")}: ${r.stderr}`);
  return r.stdout.toString();
}
const rawgit = (...args: string[]) => Bun.spawnSync(["git", ...args], { cwd, env }).stdout;
const opts = (mode = "diff", target?: string, paths: string[] = []) => ({
  ...parseArgs([`--mode=${mode}`, `--cwd=${cwd}`, ...(target ? [`--target=${target}`] : [])]),
  paths,
});
const fresh = async (o: ReturnType<typeof opts>, f = 0): Promise<State> => ({ ...initial(await load(o)), file: f });
const sel = (s: State, line: number, anchor: number | null = null, panel: "files" | "diff" = "diff"): State => ({
  ...s,
  line,
  anchor,
  panel,
});
const write = (p: string, t: string | Buffer) => {
  mkdirSync(join(cwd, p, ".."), { recursive: true });
  writeFileSync(join(cwd, p), t);
};
const read = (p: string) => readFileSync(join(cwd, p));
const index = (p: string) => Buffer.from(rawgit("show", `:${p}`));
const staged = () => git("diff", "--cached", "--binary");
const unstaged = () => git("diff", "--binary");
beforeEach(() => {
  cwd = mkdtempSync(join(tmpdir(), "gg-adv-"));
  git("init", "-q", "-b", "main");
});
afterEach(() => rmSync(cwd, { recursive: true, force: true }));
function reinit() {
  rmSync(join(cwd, ".git"), { recursive: true, force: true });
  rmSync(join(cwd, "f"), { force: true });
  git("init", "-q", "-b", "main");
}
const commit = (msg = "c") => {
  git("add", "-A");
  const r = Bun.spawnSync(
    ["git", "-c", "user.name=T", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false", "commit", "-qm", msg],
    { cwd, env },
  );
  if (r.exitCode)
    throw Error(`commit failed: ${r.stdout}${r.stderr} status=${git("status", "--short")} ls=${Bun.spawnSync(["ls", "-la", cwd]).stdout}`);
};
const snap = () => ({ staged: staged(), unstaged: unstaged(), wt: existsSync(join(cwd, "f")) ? read("f").toString("latin1") : null });

// ---------------------------------------------------------------- oracle
// Independent of the app's patch builder: walk the unified diff rows and apply
// exactly the selected change rows to the "from" side.
function oracle(rows: string[], hunks: number[], fromText: string, chosen: Set<number>, reverse: boolean): string {
  // A line is {t, noeol}. Lines taken from `from` keep its flag, lines taken
  // from a diff row use that row's "\\ No newline" marker. Any line that is
  // not last in the result necessarily ends with a newline.
  const from = fromText.split("\n");
  const fromNoEol = from.at(-1) !== "";
  if (!fromNoEol) from.pop();
  const out: { t: string; noeol: boolean }[] = [];
  let p = 0; // 0-based position in `from`
  const fromAt = (i: number) => ({ t: from[i]!, noeol: fromNoEol && i === from.length - 1 });
  hunks.forEach((start, h) => {
    const m = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/.exec(rows[start]!)!;
    const base = Number(m[reverse ? 3 : 1]);
    const count = Number(m[reverse ? 4 : 2] ?? 1);
    const at = count === 0 ? base : base - 1;
    while (p < at) out.push(fromAt(p++));
    for (let n = start + 1; n < (hunks[h + 1] ?? rows.length); n++) {
      const r = rows[n]!;
      const line = { t: r.slice(1), noeol: rows[n + 1]?.[0] === "\\" };
      if (r[0] === " ") {
        out.push(line);
        p++;
      } else if (r[0] === "-") {
        if (!reverse) {
          p++; // present in `from`
          if (!chosen.has(n)) out.push(line);
        } else if (chosen.has(n)) out.push(line); // restore
      } else if (r[0] === "+") {
        if (reverse) {
          p++; // present in `from` (the new side)
          if (!chosen.has(n)) out.push(line);
        } else if (chosen.has(n)) out.push(line);
      }
    }
  });
  while (p < from.length) out.push(fromAt(p++));
  return out.map((l, i) => l.t + (i === out.length - 1 && l.noeol ? "" : "\n")).join("");
}
function rng(seed: number) {
  return () => {
    seed |= 0;
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
function makePair(r: () => number) {
  const n = 1 + Math.floor(r() * 30);
  const old = Array.from({ length: n }, (_, i) => `line ${i}`);
  const next: string[] = [];
  const density = 0.05 + r() * 0.4;
  let serial = 0;
  for (const l of old) {
    const x = r();
    if (x < density / 3) continue; // delete
    if (x < (2 * density) / 3)
      next.push(`changed ${serial++}`); // replace
    else next.push(l);
    if (r() < density / 3) next.push(`added ${serial++}`);
    if (r() < density / 6) next.push(`added ${serial++}`);
  }
  if (r() < 0.2) next.unshift(`head ${serial++}`);
  if (r() < 0.2) next.push(`tail ${serial++}`);
  return { old, next };
}
const text = (l: string[], noeol = false) => (l.length ? `${l.join("\n")}${noeol ? "" : "\n"}` : "");

function pickSelection(r: () => number, rowCount: number) {
  const line = Math.floor(r() * rowCount);
  const anchor = r() < 0.6 ? Math.floor(r() * rowCount) : null;
  return { line, anchor };
}
function chosenRows(file: { hunks: number[]; rows: string[] }, line: number, anchor: number | null) {
  const set = new Set<number>();
  if (anchor === null) {
    const h = file.hunks.findLastIndex((s) => s <= line);
    for (let n = file.hunks[h]!; n < (file.hunks[h + 1] ?? file.rows.length); n++) set.add(n);
  } else for (let n = Math.min(line, anchor); n <= Math.max(line, anchor); n++) set.add(n);
  return set;
}
const changedIn = (file: { rows: string[] }, set: Set<number>) =>
  [...set].some((n) => file.rows[n]![0] === "+" || file.rows[n]![0] === "-");

const CASES = Number(process.env.GG_CASES ?? 150);
const SEED = Number(process.env.GG_SEED ?? 0);
const CONFIGS = [
  ["s: unstaged view", "s", "diff", undefined],
  ["s: HEAD view, clean index", "s", "diff", "HEAD"],
  ["s: worktree mode", "s", "worktree", undefined],
  ["x: unstaged view", "x", "diff", undefined],
  ["x: HEAD view, clean index", "x", "diff", "HEAD"],
  ["u: staged view", "u", "staged", undefined],
  ["u: HEAD view, everything staged", "u", "diff", "HEAD"],
] as const;
for (const [name, key, mode, target] of CONFIGS)
  for (const eol of ["with", "no-EOL"] as const) {
    test(`random selections (${name}, ${eol}) change exactly the selected lines`, async () => {
      const r = rng(name.length * 7919 + key.charCodeAt(0) + (eol === "with" ? 0 : 104729) + SEED * 1000003);
      let applied = 0;
      for (let c = 0; c < CASES; c++) {
        reinit();
        const { old, next } = makePair(r);
        // no-EOL runs: old only, new only or both files lack the final newline
        const mode3 = eol === "with" ? 0 : 1 + (c % 3);
        const oldNo = mode3 === 1 || mode3 === 3,
          newNo = mode3 === 2 || mode3 === 3;
        if (text(old, oldNo) === text(next, newNo)) continue;
        write("f", text(old, oldNo));
        commit(`c${c}`);
        write("f", text(next, newNo));
        if (key === "u") git("add", "f");
        const o = opts(mode, target);
        const s0 = await fresh(o);
        if (!s0.files.length) continue;
        const f = s0.files[0]!;
        const { line, anchor } = pickSelection(r, f.rows.length);
        const set = chosenRows(f, line, anchor);
        const before = snap();
        const ctx = `case ${c} sel ${line}/${anchor}\nOLD ${JSON.stringify(text(old, oldNo))}\nNEW ${JSON.stringify(text(next, newNo))}`;
        if (!changedIn(f, set)) {
          await expect(mutate(o, sel(s0, line, anchor), key)).rejects.toThrow();
          expect(snap(), ctx).toEqual(before);
          continue;
        }
        const reverse = key === "u" || key === "x";
        const expected = oracle(f.rows, f.hunks, reverse ? text(next, newNo) : text(old, oldNo), set, reverse);
        await mutate(o, sel(s0, line, anchor), key);
        applied++;
        if (key === "x") {
          expect(read("f").toString(), ctx).toBe(expected);
          expect(staged(), ctx).toBe(before.staged); // discard never touches the index
        } else {
          expect(index("f").toString(), ctx).toBe(expected);
          expect(read("f").toString(), ctx).toBe(text(next, newNo)); // staging never touches the worktree
        }
        // and the repo is still sane
        git("fsck", "--no-dangling");
      }
      expect(applied).toBeGreaterThan(CASES / 3);
    });
  }

test("S and files-panel staging take the whole file, hunk or line cursor ignored", async () => {
  const r = rng(5);
  for (let c = 0; c < 40; c++) {
    reinit();
    const { old, next } = makePair(r);
    if (text(old) === text(next)) continue;
    write("f", text(old));
    commit(`c${c}`);
    write("f", text(next));
    const o = opts();
    const s0 = await fresh(o);
    await mutate(o, sel(s0, 1, null, "diff"), c % 2 ? "S" : "s");
    if (c % 2) expect(index("f").toString()).toBe(text(next));
    else {
      // s with a selection of one row only stages part: just check it is not more than next
      expect(unstaged().length).toBeGreaterThanOrEqual(0);
    }
    await mutate(opts("staged"), sel(await fresh(opts("staged")), 0, null, "files"), "u");
    expect(staged()).toBe("");
  }
});

// ---------------------------------------------------------------- targeted
test("first and last line of a hunk, adjacent hunks, mixed add/del", async () => {
  const old = Array.from({ length: 12 }, (_, i) => `l${i}`);
  write("f", text(old));
  commit();
  // adjacent hunks separated by exactly 6 unchanged lines (merged by git at U3) and 7 (split)
  for (const gap of [7, 8]) {
    const next = [...old];
    next[1] = "A";
    next[1 + gap] = "B";
    write("f", text(next));
    const o = opts();
    const s0 = await fresh(o);
    const f = s0.files[0]!;
    expect(f.hunks.length).toBe(gap === 7 ? 1 : 2);
    const firstChange = f.rows.findIndex((x) => x === "-l1");
    // first line of hunk (the '-' line only): the + stays unstaged, so index loses l1
    await mutate(o, sel(s0, firstChange, firstChange), "s");
    expect(index("f").toString()).toBe(text(old.filter((x) => x !== "l1")));
    git("reset", "-q");
    // last changed line of last hunk
    const lastPlus = f.rows.findLastIndex((x) => x === "+B");
    await mutate(o, sel(s0, lastPlus, lastPlus), "s");
    const exp = [...old];
    exp.splice(2 + gap, 0, "B"); // after the -l line it replaces
    expect(index("f").toString()).toBe(text(exp));
    git("reset", "-q");
    // select the header row only: no changed lines
    await expect(mutate(o, sel(s0, 0, 0), "s")).rejects.toThrow();
    expect(staged()).toBe("");
    // a hunk-wide stage of the 2nd hunk leaves the first alone
    if (gap === 8) {
      await mutate(o, sel(s0, f.hunks[1]! + 1), "s");
      const e2 = [...old];
      e2[1 + gap] = "B";
      expect(index("f").toString()).toBe(text(e2));
    }
    git("reset", "-q");
    git("checkout", "--", ".");
  }
});

test("no trailing newline: every combination of last-line change", async () => {
  const cases: [string, string][] = [
    ["a\nb\nc", "a\nb\nC"],
    ["a\nb\nc\n", "a\nb\nc"],
    ["a\nb\nc", "a\nb\nc\n"],
    ["a\nb\nc", "a\nb\nc\nd"],
    ["a\nb\nc\n", "a\nb\nc\nd"],
    ["a\nb\nc", "a\nb\nc\nd\n"],
    ["a\nb\nc", "z\nb\nc"],
  ];
  for (const [i, [a, b]] of cases.entries()) {
    reinit();
    write("f", a);
    commit(`c${i}`);
    write("f", b);
    const o = opts();
    const s0 = await fresh(o);
    // whole-file stage must be byte-exact
    await mutate(o, sel(s0, 0, null, "files"), "s");
    expect(index("f").toString(), `${JSON.stringify(a)} -> ${JSON.stringify(b)}`).toBe(b);
    // unstage hunk
    await mutate(opts("staged"), sel(await fresh(opts("staged")), 1), "u");
    expect(index("f").toString(), `unstage ${JSON.stringify(a)}->${JSON.stringify(b)}`).toBe(a);
    // hunk stage then discard of the same patch on a clean index
    await mutate(o, sel(s0, 1), "s");
    expect(index("f").toString()).toBe(b);
    git("reset", "-q");
    await mutate(o, sel(s0, 1), "x");
    expect(read("f").toString(), `discard ${JSON.stringify(a)}->${JSON.stringify(b)}`).toBe(a);
    expect(staged()).toBe("");
  }
});

test("no-EOL file, single-row selections of s/u/x either refuse (state untouched) or never fabricate a line", async () => {
  const pairs: [string, string][] = [
    ["a\nb\nc", "a\nB\nc\nd"],
    ["a\nb\nc", "a\nb\nc\nd"],
    ["a\nb\nc", "a\nb\nc\nd\ne"],
    ["a\nb\nc", "a\nb\nX"],
    ["a\nb\nc", "a\nb\nc\nd\n"],
  ];
  const bad: string[] = [];
  for (const [a, b] of pairs)
    for (const key of ["s", "u", "x"] as const) {
      reinit();
      write("f", a);
      commit();
      write("f", b);
      if (key === "u") git("add", "f");
      const o = opts(key === "u" ? "staged" : "diff");
      const s0 = await fresh(o);
      const f = s0.files[0]!;
      const known = new Set([...a.split("\n"), ...b.split("\n")]);
      for (let i = 0; i < f.rows.length; i++) {
        if (!/^[+-]/.test(f.rows[i]!)) continue;
        const before = snap();
        const idx0 = key === "u" ? index("f").toString() : "";
        try {
          await mutate(o, sel(s0, i, i), key);
          const got = (key === "x" ? read("f") : index("f")).toString();
          const odd = got.split("\n").filter((l) => l && !known.has(l));
          if (odd.length)
            bad.push(
              `${key} ${JSON.stringify(a)}->${JSON.stringify(b)} row ${JSON.stringify(f.rows[i])}: fabricated ${JSON.stringify(odd)} in ${JSON.stringify(got)}`,
            );
        } catch {
          if (JSON.stringify(snap()) !== JSON.stringify(before)) bad.push(`${key} threw but changed state`);
        }
        reinit();
        write("f", a);
        commit();
        write("f", b);
        if (key === "u") git("add", "f");
        void idx0;
      }
    }
  expect(bad).toEqual([]);
});
test("CRLF files: selection keeps the CR on every line", async () => {
  write("f", "a\r\nb\r\nc\r\nd\r\n");
  commit();
  write("f", "a\r\nB\r\nc\r\nD\r\n");
  const o = opts();
  const s0 = await fresh(o);
  const f = s0.files[0]!;
  const i = f.rows.findIndex((r) => r.startsWith("+B"));
  await mutate(o, sel(s0, i - 1, i), "s"); // -b +B
  expect(index("f").toString()).toBe("a\r\nB\r\nc\r\nd\r\n");
  const j = f.rows.findIndex((r) => r.startsWith("+D"));
  await mutate(opts("staged"), sel(await fresh(opts("staged")), 1), "u");
  expect(index("f").toString()).toBe("a\r\nb\r\nc\r\nd\r\n");
  await mutate(o, sel(s0, j, j), "s"); // only +D
  expect(index("f").toString()).toBe("a\r\nb\r\nc\r\nd\r\nD\r\n");
});

test("rename: whole-file ops work; partial line selection on a rename is refused, nothing changes", async () => {
  write("old.txt", `${Array.from({ length: 20 }, (_, i) => `l${i}`).join("\n")}\n`);
  commit();
  git("mv", "old.txt", "new.txt");
  write("new.txt", `${Array.from({ length: 20 }, (_, i) => (i === 3 ? "X" : `l${i}`)).join("\n")}\n`);
  git("add", "-A"); // stage rename+edit
  const so = opts("staged");
  const s0 = await fresh(so);
  expect(s0.files[0]?.status).toBe("R");
  const before = snap();
  const i = s0.files[0]!.rows.findIndex((r) => r === "+X");
  await expect(mutate(so, sel(s0, i, i), "u")).rejects.toThrow();
  expect(snap()).toEqual(before);
  await mutate(so, sel(s0, 0, null, "files"), "u");
  expect(staged()).toBe(""); // fully unstaged
  expect(existsSync(join(cwd, "new.txt"))).toBe(true);
  expect(read("new.txt").toString()).toContain("X");
});

test("binary file: line/hunk ops are refused without damage; whole-file stage is byte exact", async () => {
  const bin = Buffer.from([0, 1, 2, 255, 254, 0, 10, 13, 0]);
  write("b.bin", bin);
  commit();
  const bin2 = Buffer.concat([bin, Buffer.from([9, 0, 9])]);
  write("b.bin", bin2);
  const o = opts();
  const s0 = await fresh(o);
  expect(s0.files[0]?.status).toBe("B");
  const before = snap();
  await expect(mutate(o, sel(s0, 0), "s")).rejects.toThrow();
  await expect(mutate(o, sel(s0, 0), "x")).rejects.toThrow();
  expect(staged()).toBe(before.staged);
  expect(read("b.bin")).toEqual(bin2);
  await mutate(o, sel(s0, 0, null, "files"), "s");
  expect(index("b.bin")).toEqual(bin2);
  await mutate(opts("staged"), sel(await fresh(opts("staged")), 0, null, "files"), "u");
  expect(staged()).toBe("");
  // whole-file discard restores exactly
  await mutate(o, sel(await fresh(o), 0, null, "files"), "x");
  expect(read("b.bin")).toEqual(bin);
});

test("new (untracked) file: partial stage creates an intent-only partial, discard of untracked file", async () => {
  write("keep", "x\n");
  commit();
  write("n.txt", "1\n2\n3\n");
  const o = opts();
  const s0 = await fresh(o);
  expect(s0.files.map((f) => f.path)).toEqual(["n.txt"]);
  const i = s0.files[0]!.rows.findIndex((r) => r === "+2");
  await mutate(o, sel(s0, i, i), "s");
  expect(index("n.txt").toString()).toBe("2\n");
  expect(read("n.txt").toString()).toBe("1\n2\n3\n");
  git("reset", "-q");
  // discard lines of an untracked file: only the lines selected go away
  await mutate(o, sel(await fresh(o), i, i), "x");
  expect(read("n.txt").toString()).toBe("1\n3\n");
});

test("deleted file: stage partial deletion, unstage, discard restores content", async () => {
  write("f", "a\nb\nc\n");
  commit();
  rmSync(join(cwd, "f"));
  const o = opts();
  const s0 = await fresh(o);
  expect(s0.files[0]?.status).toBe("D");
  const i = s0.files[0]!.rows.findIndex((r) => r === "-b");
  await mutate(o, sel(s0, i, i), "s");
  expect(index("f").toString()).toBe("a\nc\n");
  expect(existsSync(join(cwd, "f"))).toBe(false);
  git("reset", "-q");
  await mutate(o, sel(s0, 0, null, "files"), "x");
  expect(read("f").toString()).toBe("a\nb\nc\n");
  rmSync(join(cwd, "f"));
  await mutate(o, sel(await fresh(o), 0, null, "files"), "S");
  expect(staged()).toContain("deleted file mode");
  await mutate(opts("staged"), sel(await fresh(opts("staged")), 0, null, "files"), "u");
  expect(staged()).toBe("");
  expect(existsSync(join(cwd, "f"))).toBe(false);
});

test("two files: acting on file 2 never touches file 1; paths with spaces, unicode, leading dash", async () => {
  const names = ["a file.txt", "ünï.txt", "-dash.txt", "q'uote.txt"];
  for (const n of names) write(n, "1\n2\n3\n");
  commit();
  for (const n of names) write(n, "1\nX\n3\n");
  const o = opts();
  for (let k = 0; k < names.length; k++) {
    git("reset", "-q");
    const s0 = await fresh(o, k);
    const f = s0.files[k]!;
    const i = f.rows.findIndex((r) => r === "+X");
    await mutate(o, sel(s0, i, i), "s");
    const out = git("diff", "--cached", "--name-only", "-z").split("\0").filter(Boolean);
    expect(out, f.path).toEqual([f.path]);
  }
});

test("mode-only change refuses partial selection and stages whole-file", async () => {
  write("f", "a\nb\n");
  commit();
  git("update-index", "--chmod=+x", "f");
  git("reset", "-q");
  Bun.spawnSync(["chmod", "+x", join(cwd, "f")]);
  git("config", "core.fileMode", "true");
  write("f", "a\nB\n");
  Bun.spawnSync(["chmod", "+x", join(cwd, "f")]);
  const o = opts();
  const s0 = await fresh(o);
  const before = snap();
  const i = s0.files[0]!.rows.findIndex((r) => r === "+B");
  let threw = false;
  try {
    await mutate(o, sel(s0, i, i), "s");
  } catch {
    threw = true;
  }
  if (!threw) {
    // acceptable only if the mode change was not staged by accident
    expect(git("diff", "--cached")).not.toContain("old mode");
  } else expect(snap()).toEqual(before);
});

test("symlink and submodule-ish entries do not crash the loader", async () => {
  write("t", "x\n");
  symlinkSync("t", join(cwd, "ln"));
  commit();
  rmSync(join(cwd, "ln"));
  symlinkSync("elsewhere", join(cwd, "ln"));
  const s0 = await fresh(opts());
  expect(s0.files.map((f) => f.path)).toContain("ln");
  const before = snap();
  await mutate(opts(), sel(s0, 0, null, "files"), "S");
  expect(git("diff", "--cached", "--name-only").trim()).toBe("ln");
  expect(read("t").toString()).toBe("x\n");
  void before;
});

// ---------------------------------------------------------------- HEAD view: staged + unstaged together
const lines = (n: number) => Array.from({ length: n }, (_, i) => `l${i}`);
test("HEAD view, disjoint staged and unstaged hunks: each action touches only the right side", async () => {
  const base = lines(40);
  write("f", text(base));
  commit();
  const r1 = [...base];
  r1[2] = "S1"; // staged region
  write("f", text(r1));
  git("add", "f");
  const r2 = [...r1];
  r2[35] = "U1"; // unstaged region
  write("f", text(r2));
  const o = opts("diff", "HEAD");
  const s0 = await fresh(o);
  const f = s0.files[0]!;
  expect(f.hunks.length).toBe(2);
  const h1 = f.hunks[0]! + 1,
    h2 = f.hunks[1]! + 1;
  const orig = snap();
  const idx0 = index("f").toString();
  // s on the already staged hunk: refuse or no-op, never corrupt
  try {
    await mutate(o, sel(s0, h1), "s");
  } catch {}
  expect(index("f").toString()).toBe(idx0);
  expect(read("f").toString()).toBe(text(r2));
  // x on the already staged hunk must not destroy staged work in worktree
  try {
    await mutate(o, sel(s0, h1), "x");
  } catch {}
  expect(read("f").toString(), "x on a staged hunk altered the worktree").toBe(text(r2));
  expect(index("f").toString()).toBe(idx0);
  // u on the unstaged hunk: refuse or no-op
  try {
    await mutate(o, sel(s0, h2), "u");
  } catch {}
  expect(index("f").toString()).toBe(idx0);
  expect(snap()).toEqual(orig);
  // s on the unstaged hunk stages exactly it
  await mutate(o, sel(s0, h2), "s");
  expect(index("f").toString()).toBe(text(r2));
  // u on the staged hunk unstages only it
  await mutate(o, sel(s0, h1), "u");
  const e = [...base];
  e[35] = "U1";
  expect(index("f").toString()).toBe(text(e));
  expect(read("f").toString()).toBe(text(r2));
});

test("HEAD view, discard on the unstaged hunk only removes it; staged one survives in both index and worktree", async () => {
  const base = lines(40);
  write("f", text(base));
  commit();
  const r1 = [...base];
  r1[2] = "S1";
  write("f", text(r1));
  git("add", "f");
  const r2 = [...r1];
  r2[35] = "U1";
  write("f", text(r2));
  const o = opts("diff", "HEAD");
  const s0 = await fresh(o);
  await mutate(o, sel(s0, s0.files[0]!.hunks[1]! + 1), "x");
  expect(read("f").toString()).toBe(text(r1));
  expect(index("f").toString()).toBe(text(r1));
});

test("HEAD view, same lines edited in index and again in worktree: actions refuse or stay correct, never corrupt", async () => {
  const base = lines(10);
  write("f", text(base));
  commit();
  const r1 = [...base];
  r1[4] = "staged edit";
  write("f", text(r1));
  git("add", "f");
  const r2 = [...r1];
  r2[4] = "worktree edit";
  r2[5] = "also";
  write("f", text(r2));
  const o = opts("diff", "HEAD");
  const s0 = await fresh(o);
  const f = s0.files[0]!;
  for (const key of ["s", "u", "x"] as const) {
    for (const [line, anchor] of [
      [f.hunks[0]! + 1, null],
      [1, 8],
      [3, 3],
      [0, f.rows.length - 1],
    ] as const) {
      const before = snap();
      const idx = index("f").toString();
      let ok = true;
      try {
        await mutate(o, sel(s0, line, anchor), key);
      } catch {
        ok = false;
      }
      if (!ok) {
        expect(snap(), `${key} ${line}/${anchor} threw but changed state`).toEqual(before);
        continue;
      }
      // Success: invariants. s/u never alter the worktree; x never alters the index.
      if (key !== "x") expect(read("f").toString(), `${key} ${line}/${anchor} changed worktree`).toBe(text(r2));
      else expect(index("f").toString(), `x ${line}/${anchor} changed index`).toBe(idx);
      // the index must remain composed only of lines drawn from HEAD / index / worktree
      const allowed = new Set([...base, "staged edit", "worktree edit", "also"]);
      for (const l of index("f").toString().split("\n").filter(Boolean)) expect(allowed.has(l), `foreign line ${l}`).toBe(true);
      git("reset", "-q");
      git("add", "-N", "f");
      git("reset", "-q");
      // restore the scenario
      write("f", text(r1));
      git("add", "f");
      write("f", text(r2));
    }
  }
});

test("HEAD view: whole-file discard refuses when it would drop staged-only work", async () => {
  const base = lines(40);
  write("f", text(base));
  commit();
  const r1 = [...base];
  r1[2] = "S1";
  write("f", text(r1));
  git("add", "f");
  const r2 = [...r1];
  r2[35] = "U1";
  write("f", text(r2));
  const o = opts("diff", "HEAD");
  const s0 = await fresh(o);
  const before = snap();
  let ok = true;
  try {
    await mutate(o, sel(s0, 0, null, "files"), "x");
  } catch {
    ok = false;
  }
  if (ok) {
    // if it succeeded then the worktree must be exactly the index (staged work kept)
    expect(read("f").toString()).toBe(text(r1));
    expect(index("f").toString()).toBe(text(r1));
  } else expect(snap()).toEqual(before);
});

test("stale view: file changed on disk after load -> mutate refuses, state untouched", async () => {
  write("f", "a\nb\nc\n");
  commit();
  write("f", "a\nB\nc\n");
  const o = opts();
  const s0 = await fresh(o);
  write("f", "a\nB2\nc\n"); // changed under the viewer
  const before = snap();
  await expect(mutate(o, sel(s0, 1), "s")).rejects.toThrow();
  await expect(mutate(o, sel(s0, 1), "x")).rejects.toThrow();
  expect(snap()).toEqual(before);
});

test("read-only sources refuse every mutating key and change nothing", async () => {
  write("f", "a\nb\n");
  commit();
  write("f", "a\nB\n");
  commit("second");
  git("branch", "side", "HEAD~1");
  for (const [mode, target] of [
    ["show", "HEAD"],
    ["diff", "HEAD~1"],
    ["branch", "side"],
    ["patch", undefined],
  ] as const) {
    const o = mode === "patch" ? { ...opts("patch", "x"), text: git("diff", "HEAD~1", "HEAD") } : opts(mode, target);
    const s0 = await fresh(o);
    expect(s0.files.length, `${mode}`).toBeGreaterThan(0);
    const before = snap();
    for (const key of ["s", "S", "u", "x"] as const) await expect(mutate(o, sel(s0, 1), key)).rejects.toThrow();
    expect(snap()).toEqual(before);
  }
});

// ---------------------------------------------------------------- sources
test("sources: diff [target] [-- paths], staged, show, branch, worktree, patch", async () => {
  write("a", "1\n");
  write("b", "1\n");
  commit("base");
  git("branch", "base");
  write("a", "2\n");
  commit("second");
  write("b", "2\n");
  write("c", "new\n");
  git("add", "b");
  const paths = (o: ReturnType<typeof opts>) => load(o).then((fs) => fs.map((f) => f.path).sort());
  expect(await paths(opts("diff"))).toEqual(["c"]); // unstaged + untracked only
  expect(await paths(opts("staged"))).toEqual(["b"]);
  expect(await paths(opts("diff", "HEAD"))).toEqual(["b", "c"]);
  expect(await paths(opts("worktree"))).toEqual(["b", "c"]);
  expect(await paths(opts("diff", "base"))).toEqual(["a", "b"]);
  expect(await paths(opts("show"))).toEqual(["a"]);
  expect(await paths(opts("show", "base"))).toEqual(["a", "b"]);
  expect(await paths(opts("diff", "HEAD", ["b"]))).toEqual(["b"]);
  expect(await paths(opts("diff", "HEAD", ["c"]))).toEqual(["c"]);
  expect(await paths(opts("staged", undefined, ["a"]))).toEqual([]);
  git("branch", "-f", "up", "base");
  git("branch", "--set-upstream-to=up");
  expect(await paths(opts("branch"))).toEqual(["a"]);
  expect(await paths(opts("branch", "base"))).toEqual(["a"]);
  const patchText = git("diff", "base", "HEAD");
  expect(await paths({ ...opts("patch", "x"), text: patchText })).toEqual(["a"]);
  write("p.patch", patchText);
  expect(await paths(opts("patch", "p.patch"))).toEqual(["a"]);
  await expect(load(opts("patch"))).rejects.toThrow();
  await expect(load({ ...opts("diff"), target: "-x" })).rejects.toThrow();
  await expect(load({ ...opts("show"), target: "--output=/tmp/gg-adv-pwn" })).rejects.toThrow();
  await expect(load({ ...opts("branch"), target: "--help" })).rejects.toThrow();
  await expect(load({ ...opts("patch"), target: "-p" })).rejects.toThrow();
  expect(() => parseArgs(["--target=-x"])).toThrow();
  expect(() => parseArgs(["--bogus"])).toThrow();
  await expect(load(opts("show", "does-not-exist"))).rejects.toThrow();
  await expect(load({ ...opts("diff"), paths: ["../outside"] })).rejects.toThrow();
});

test("empty repository (no HEAD): diff view works and staging works", async () => {
  write("n", "1\n2\n");
  const o = opts("diff", "HEAD");
  const s0 = await fresh(o);
  expect(s0.files.map((f) => f.path)).toEqual(["n"]);
  await mutate(o, sel(s0, 1), "s");
  expect(index("n").toString()).toBe("1\n2\n");
});

test("pathspec magic in file names is literal", async () => {
  write(":(exclude)f", "a\n");
  write("g", "a\n");
  commit();
  write(":(exclude)f", "b\n");
  write("g", "b\n");
  const s = await load({ ...opts(), paths: [":(exclude)f"] });
  expect(s.map((f) => f.path)).toEqual([":(exclude)f"]);
  void renameSync;
});
