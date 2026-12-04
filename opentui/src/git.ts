// Git source adapter, based on lazydiff-tui/src/git.ts. No shell and no
// parsing git's human-readable status to decide which paths to change.
import { resolve } from "node:path";
import type { State } from "./model.ts";
import { parse, selection } from "./patch.ts";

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
export async function mutate(o: Options, s: State, key: "s" | "S" | "u" | "x") {
  if (!writable(o)) throw Error("This source is read-only");
  const staged = o.mode === "staged";
  if ((key === "u" && !staged) || ((key === "s" || key === "S") && staged)) throw Error("Switch staged/unstaged source first");
  const file = s.files[s.file];
  if (!file) throw Error("No file selected");
  const root = await repoRoot(o.cwd);
  // Never reverse a HEAD-vs-worktree hunk onto staged work. Bind the
  // operation to the exact reviewed snapshot; reject stale file selections.
  const fresh = (await load(o)).find((f) => f.raw === file.raw);
  if (!fresh) throw Error("File changed; reload before applying");
  const whole = key === "S" || s.panel === "files";
  let patch = chosen(s, whole, staged || key === "x");
  if (!staged && (o.target === "HEAD" || o.mode === "worktree")) {
    const unstaged = (await load({ ...o, mode: "diff", target: undefined })).find((f) => f.path === file.path);
    if (whole && key !== "x" && unstaged) patch = unstaged.raw;
    else if (unstaged?.raw !== file.raw) throw Error("Index differs from HEAD; switch to staged/unstaged (i)");
  }
  if (file.status === "U") throw Error("Resolve the conflict before staging");
  await git(
    root,
    ["apply", "--whitespace=nowarn", ...(key === "x" && !staged ? [] : ["--cached"]), ...(staged || key === "x" ? ["-R"] : []), "-"],
    patch,
  );
}
