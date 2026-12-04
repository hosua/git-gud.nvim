import { afterEach, beforeEach, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { load, mutate, parseArgs } from "../src/git";
import { initial, reduce } from "../src/model";

let cwd: string;
const opts = (mode = "diff", target?: string) => parseArgs([`--mode=${mode}`, `--cwd=${cwd}`, ...(target ? [`--target=${target}`] : [])]);
const git = (...args: string[]) => {
  const r = Bun.spawnSync(
    ["git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", ...args],
    { cwd },
  );
  if (r.exitCode) throw Error(r.stderr.toString());
  return r.stdout.toString();
};
const original = Array.from({ length: 25 }, (_, i) => String(i)).join("\n");
const changed = `first\nsecond\n${original}\nlast`;
beforeEach(() => {
  cwd = mkdtempSync(join(tmpdir(), "git-gud-"));
  git("init", "-q", "-b", "main");
  writeFileSync(join(cwd, "a file"), original);
  git("add", ".");
  git("commit", "-qm", "base");
  writeFileSync(join(cwd, "a file"), changed);
});
afterEach(() => rmSync(cwd, { recursive: true, force: true }));

test("s stage hunk; u unstage hunk; S stage file including missing newline", async () => {
  const data = await load(opts());
  await mutate(opts(), initial(data), "s");
  expect(git("diff", "--cached")).toContain("+first");
  expect(git("diff", "--cached")).not.toContain("+last");
  await mutate(opts("staged"), initial(await load(opts("staged"))), "u");
  expect(git("diff", "--cached")).toBe("");
  await mutate(opts(), initial(await load(opts())), "S");
  expect(git("show", ":a file")).toBe(changed);
});
test("V selects one insertion; reverse selection removes only that insertion from index", async () => {
  const state = initial(await load(opts()));
  const select = (s: typeof state) => reduce(reduce(s, "j"), "V");
  await mutate(opts(), select(state), "s");
  expect(git("show", ":a file")).toBe(`first\n${original}`);
  await mutate(opts(), initial(await load(opts())), "S");
  await mutate(opts("staged"), select(initial(await load(opts("staged")))), "u");
  expect(git("show", ":a file")).toBe(`second\n${original}\nlast`);
});
test("discard uses the reviewed unstaged patch only, never touches the index", async () => {
  const state = initial(await load(opts()));
  await mutate(opts(), state, "x");
  expect(readFileSync(join(cwd, "a file"), "utf8")).toBe(`${original}\nlast`);
  expect(git("diff", "--cached")).toBe("");
  await expect(mutate(opts(), state, "x")).rejects.toThrow();
});
test("files panel stages a complete file; staged discard only unstages", async () => {
  await mutate(opts(), reduce(initial(await load(opts())), "tab"), "s");
  expect(git("diff")).toBe("");
  await mutate(opts("staged"), reduce(initial(await load(opts("staged"))), "tab"), "x");
  expect(git("diff", "--cached")).toBe("");
  expect(readFileSync(join(cwd, "a file"), "utf8")).toBe(changed);
});
test("HEAD: sequential stages and unstage operate on matching hunks even when the index is mixed", async () => {
  const o = opts("diff", "HEAD");
  await mutate(o, initial(await load(o)), "s");
  const state = initial(await load(o));
  await expect(mutate(o, state, "x")).rejects.toThrow();
  await mutate(o, reduce(state, "}"), "s");
  expect(git("show", ":a file")).toBe(changed);
  await mutate(o, state, "u");
  expect(git("show", ":a file")).toBe(`${original}\nlast`);
});
test("partial creation, reverse and discard retain file mode, tabs, CRLF and missing EOF newline", async () => {
  const o = { ...opts(), paths: ["new name"] };
  const staged = { ...o, mode: "staged" as const };
  writeFileSync(join(cwd, "new name"), "\tfirst\r\nsecond\nlast");
  const first = (s: ReturnType<typeof initial>) => reduce(reduce(s, "j"), "V");
  await mutate(o, first(initial(await load(o))), "s");
  expect(git("show", ":new name")).toBe("\tfirst\r\n");
  await mutate(o, initial(await load(o)), "S");
  await mutate(staged, first(initial(await load(staged))), "u");
  expect(git("show", ":new name")).toBe("second\nlast");
  await mutate(o, initial(await load(o)), "x");
  expect(readFileSync(join(cwd, "new name"), "utf8")).toBe("second\nlast");
});
test("source forms, literal path limits, patch text and historical read-only", async () => {
  expect(() => opts("show", "--stat")).toThrow();
  writeFileSync(join(cwd, "-new"), "new\n");
  expect((await load(parseArgs([`--cwd=${cwd}`, "--target=HEAD", "--", "-new"]))).map((f) => f.path)).toEqual(["-new"]);
  git("branch", "base");
  git("branch", "--set-upstream-to=base");
  expect(await load(opts("branch"))).toEqual([]);
  expect((await load(opts("worktree"))).length).toBe(2);
  const commit = await load(opts("show", "HEAD"));
  expect(commit[0]?.path).toBe("a file");
  await expect(mutate(opts("show"), initial(commit), "x")).rejects.toThrow();
  expect(await load({ ...opts("patch", "unused"), text: git("diff") })).toEqual(await load({ ...opts(), paths: ["a file"] }));
  const text = git("diff");
  writeFileSync(join(cwd, "changes.patch"), text);
  expect(await load(parseArgs(["--mode=patch", `--text=${text}`]))).toEqual(await load(opts("patch", "changes.patch")));
});
