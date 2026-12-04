// Git source adapter, based on lazydiff-tui/src/git.ts. No shell and no
// parsing git's human-readable status to decide which paths to change.
import { resolve } from "node:path";
import type { State } from "./model.ts";
import { type FileDiff, parse, selection } from "./patch.ts";

const MODES = ["diff", "staged", "show", "worktree", "branch", "patch"] as const;
export type Mode = (typeof MODES)[number];
export interface Options {
  mode: Mode;
  cwd: string;
  paths: string[];
  target?: string;
  text?: string;
}
export function parseArgs(args: string[]): Options {
  const o: Options = { cwd: process.cwd(), mode: "diff", paths: [] };
  for (let i = 0; i < args.length; i++) {
    const a = args[i]!;
    if (a === "--") {
      o.paths = args.slice(i + 1);
      break;
    }
    if (a.startsWith("--cwd=")) o.cwd = resolve(a.slice(6));
    else if (a.startsWith("--target=")) o.target = a.slice(9);
    else if (a.startsWith("--text=")) o.text = a.slice(7);
    else if (a.startsWith("--mode=") && MODES.includes(a.slice(7) as Mode)) o.mode = a.slice(7) as Mode;
    else throw Error(`Unknown option: ${a}`);
  }
  if (o.target?.startsWith("-")) throw Error("Target must not start with '-'");
  return o;
}
export const writable = (o: Options) =>
  o.mode === "staged" || o.mode === "worktree" || (o.mode === "diff" && (!o.target || o.target === "HEAD"));
async function git(cwd: string, args: string[], input?: string, allowed = [0]) {
  const p = Bun.spawn(["git", "--no-pager", "--literal-pathspecs", "-c", "core.quotepath=false", ...args], {
    cwd,
    stdin: input === undefined ? "ignore" : new Blob([input]),
    stdout: "pipe",
    stderr: "pipe",
    env: { ...process.env, GIT_TERMINAL_PROMPT: "0", GIT_OPTIONAL_LOCKS: "0", LC_ALL: "C" },
  });
  const [bytes, stderr, code] = await Promise.all([new Response(p.stdout).arrayBuffer(), new Response(p.stderr).text(), p.exited]);
  if (!allowed.includes(code)) throw Error(stderr.trim() || `git ${args[0]} exited ${code}`);
  return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
}
export const repoRoot = async (cwd: string) => (await git(cwd, ["rev-parse", "--show-toplevel"])).replace(/\n$/, "");
const flags = ["--binary", "--no-color", "--no-textconv", "--no-ext-diff", "--no-relative", "--src-prefix=a/", "--dst-prefix=b/", "-M"];
async function branchBase(o: Options) {
  for (const ref of [o.target, "@{upstream}", "origin/HEAD", "main", "master"].filter((s): s is string => !!s)) {
    if (await git(o.cwd, ["rev-parse", "--verify", "--quiet", `${ref}^{commit}`], undefined, [0, 1])) return ref;
  }
  throw Error("No upstream or base branch");
}
export async function load(o: Options) {
  if (o.target?.startsWith("-")) throw Error("Target must not start with '-'");
  if (o.mode === "patch") {
    if (o.text !== undefined) return parse(o.text);
    if (!o.target) throw Error("Patch mode needs a file or patch text");
    return parse(await Bun.file(resolve(o.cwd, o.target)).text());
  }
  const paths = ["--", ...o.paths];
  if (o.mode === "show")
    return parse(await git(o.cwd, ["show", "--format=", "-m", "--first-parent", ...flags, o.target || "HEAD", ...paths]));
  if (o.mode === "branch") return parse(await git(o.cwd, ["diff", ...flags, `${await branchBase(o)}...HEAD`, ...paths]));
  const target = o.mode === "worktree" ? "HEAD" : o.target;
  const args = ["diff", ...flags];
  if (o.mode === "staged") args.push("--cached");
  else if (target === "HEAD" && !(await git(o.cwd, ["rev-parse", "--verify", "--quiet", "HEAD"], undefined, [0, 1]))) {
    args.push((await git(o.cwd, ["hash-object", "-t", "tree", "--stdin"], "")).trim());
  } else if (target) args.push(target);
  let text = await git(o.cwd, [...args, ...paths]);
  if (o.mode !== "staged" && (!target || target === "HEAD")) {
    const root = await repoRoot(o.cwd);
    const list = await git(o.cwd, ["ls-files", "--full-name", "--others", "--exclude-standard", "-z", ...paths]);
    for (const path of list.split("\0").filter(Boolean)) {
      text += await git(root, ["diff", ...flags, "--no-index", "--", "/dev/null", path], undefined, [0, 1]);
    }
  }
  return parse(text);
}
export function chosen(s: State, whole = false, reverse = false) {
  const f = s.files[s.file];
  if (!f) throw Error("No file selected");
  return whole || s.panel === "files" ? f.raw : selection(f, s.line, s.anchor, reverse);
}

// HEAD shows staged and unstaged work together. Before acting there, locate
// the reviewed hunks in the actual patch to apply. Staging/discard shares
// worktree coordinates; unstaging shares HEAD coordinates. Never identify a
// hunk just by its contents: the same text can occur twice in the file.
function againstIndex(s: State, actual: FileDiff | undefined, whole: boolean, unstage: boolean, reverse: boolean) {
  const mismatch = () => new Error("Selection differs from the index; switch to staged/unstaged (i)");
  if (!actual) throw mismatch();
  if (whole) return actual.raw;
  const reviewed = s.files[s.file]!;
  if (reviewed.raw === actual.raw) return chosen(s, false, reverse);
  const hunkAt = (n: number) => reviewed.hunks.findLastIndex((start) => start <= n);
  const lo = hunkAt(Math.min(s.anchor ?? s.line, s.line)),
    hi = hunkAt(Math.max(s.anchor ?? s.line, s.line));
  if (lo < 0 || reviewed.status !== actual.status) throw mismatch();
  const coordinate = (r: string) => /^@@ -(\d+(?:,\d+)?) \+(\d+(?:,\d+)?) @@/.exec(r)?.[unstage ? 1 : 2];
  let first = -1;
  for (let h = lo; h <= hi; h++) {
    const start = reviewed.hunks[h]!;
    const at = actual.hunks.findIndex((n) => coordinate(actual.rows[n]!) === coordinate(reviewed.rows[start]!));
    if (at < 0 || (first >= 0 && at !== first + h - lo)) throw mismatch();
    if (first < 0) first = at;
    const n = actual.hunks[at]!;
    const body = reviewed.rows.slice(start + 1, reviewed.hunks[h + 1]);
    const other = actual.rows.slice(n + 1, actual.hunks[at + 1]);
    if (body.length !== other.length || !body.every((r, i) => r === other[i])) throw mismatch();
  }
  const offset = actual.hunks[first]! - reviewed.hunks[lo]!;
  return selection(actual, s.line + offset, s.anchor === null ? null : s.anchor + offset, reverse);
}
export async function mutate(o: Options, s: State, key: "s" | "S" | "u" | "x") {
  if (!writable(o)) throw Error("This source is read-only");
  const staged = o.mode === "staged";
  const combined = o.target === "HEAD" || o.mode === "worktree";
  const unstage = staged || key === "u",
    reverse = unstage || key === "x";
  if ((key === "u" && !staged && !combined) || ((key === "s" || key === "S") && staged)) throw Error("Switch staged/unstaged source first");
  const file = s.files[s.file];
  if (!file) throw Error("No file selected");
  const root = await repoRoot(o.cwd);
  // Never reverse a HEAD-vs-worktree hunk onto staged work. Bind the
  // operation to the exact reviewed snapshot; reject stale file selections.
  const fresh = (await load(o)).find((f) => f.raw === file.raw);
  if (!fresh) throw Error("File changed; reload before applying");
  const whole = key === "S" || s.panel === "files";
  let patch: string;
  if (!staged && combined) {
    const actual = (await load({ ...o, mode: unstage ? "staged" : "diff", target: undefined })).find((f) => f.path === file.path);
    // A whole-file discard must not remove lines absent from the displayed
    // diff (e.g. an unstaged edit that cancels an already staged change).
    if (key === "x" && whole && actual?.raw !== file.raw) throw Error("Switch to unstaged (i) before discarding the file");
    patch = againstIndex(s, actual, whole, unstage, reverse);
  } else patch = chosen(s, whole, reverse);
  if (file.status === "U") throw Error("Resolve the conflict before staging");
  await git(
    root,
    ["apply", "--whitespace=nowarn", ...(key === "x" && !staged ? [] : ["--cached"]), ...(reverse ? ["-R"] : []), "-"],
    patch,
  );
}
