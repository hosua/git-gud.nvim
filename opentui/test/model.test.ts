import { expect, test } from "bun:test";
import { bindings, initial, reduce } from "../src/model";
import { parse } from "../src/patch";
export const patch = "diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -1 +1 @@\n-old\n+new\n@@ -19 +19 @@\n-two\n+three\n";
test("plain unified patch and git-quoted filenames keep their real paths", () => {
  expect(parse("--- before.txt\tdate\n+++ after.txt\tdate\n@@ -1 +1 @@\n-a\n+b\n")[0]?.path).toBe("after.txt");
  expect(parse('diff --git "a/a\\tb" "b/a\\tb"\n--- "a/a\\tb"\n+++ "b/a\\tb"\n@@ -1 +1 @@\n-a\n+b\n')[0]?.path).toBe("a\tb");
});
test("hunk/file movement and selection", () => {
  const s = initial(parse(patch + patch.replaceAll("/f", "/g")));
  expect(reduce(s, "}").line).toBe(3);
  expect(reduce(reduce(s, "}"), "}").file).toBe(1);
  expect(reduce(reduce(s, "]"), "[").file).toBe(0);
  expect(reduce(reduce(s, "V"), "j").anchor).toBe(0);
  expect(reduce(reduce(s, "V"), "]").anchor).toBeNull();
});
test("legend has unique bindings and a description for every active key", () => {
  for (const panel of ["files", "diff"] as const) {
    const keys = bindings({ ...initial(parse(patch)), panel }, "diff");
    expect(new Set(keys.map((k) => k.key)).size).toBe(keys.length);
    expect(keys.every((k) => k.desc && k.action)).toBe(true);
    expect(keys.find((k) => k.key === "s")?.desc).toContain(panel === "files" ? "file" : "hunk");
  }
});

// design/docs/07-ui-guidelines.md "Standard navigation": a diff window binds
// all of these, lists them in its legend and makes each do something.
const rows = (n: number) =>
  `diff --git a/f b/f\n--- a/f\n+++ b/f\n${Array.from({ length: n }, (_, i) => `@@ -${i * 20 + 1} +${i * 20 + 1} @@\n-a${i}\n+b${i}\n`).join("")}`;
test("rule 07 standard navigation is bound, listed in the legend and does something", () => {
  const s = initial(parse(rows(3) + rows(2).replaceAll("/f", "/g")));
  const keys = bindings(s, "diff");
  const bound = new Set(keys.flatMap((k) => [k.key, ...(k.also ?? [])]));
  const legend = keys.map((k) => k.label ?? k.key).join(" ");
  for (const k of ["j", "k", "down", "up", "S-down", "S-up", "J", "K", "C-d", "C-u", "g", "G", "/", "n", "N", "q"])
    expect(bound.has(k)).toBe(true);
  for (const shown of ["gg", "G", "J", "K", "<C-d>", "<C-u>", "S-down", "S-up", "/", "n", "N"]) expect(legend).toContain(shown);
  // keys with the same name never appear twice
  const all = keys.flatMap((k) => [k.key, ...(k.also ?? [])]);
  expect(new Set(all).size).toBe(all.length);
  // header jumps: J, C-d, S-down = }, K, C-u, S-up = {
  for (const [a, b] of [
    ["J", "}"],
    ["C-d", "}"],
    ["S-down", "}"],
  ] as const)
    expect(reduce(s, a)).toEqual(reduce(s, b));
  const mid = reduce(reduce(s, "}"), "}");
  for (const [a, b] of [
    ["K", "{"],
    ["C-u", "{"],
    ["S-up", "{"],
  ] as const)
    expect(reduce(mid, a)).toEqual(reduce(mid, b));
  expect(reduce(mid, "K").line).toBeLessThan(mid.line);
  // in the files panel the same keys step files
  const files = { ...s, panel: "files" as const };
  expect(reduce(files, "J").file).toBe(1);
  expect(reduce(reduce(files, "J"), "K").file).toBe(0);
  // gg and G
  const end = reduce(s, "G");
  expect(end.line).toBe(s.files[0]!.rows.length - 1);
  expect(reduce(reduce(end, "g"), "g").line).toBe(0);
  expect(reduce(reduce(end, "g"), "j").pending).toBe("");
  expect(reduce(reduce(end, "g"), "j").line).toBe(end.line);
  expect(reduce(files, "G").file).toBe(1);
  expect(reduce(reduce(reduce(files, "G"), "g"), "g").file).toBe(0);
});
test("/ searches the diff rows, n and N walk the matches and wrap, a miss says so", () => {
  const s = initial(parse(rows(3)));
  const typed = (st: typeof s, text: string) =>
    reduce(
      [...text].reduce((a, c) => reduce(a, `type:${c}`), reduce(st, "/")),
      "return",
    );
  expect(bindings(reduce(s, "/"), "diff").map((k) => k.key)).toEqual(["return", "escape", "backspace"]);
  const found = typed(s, "b1");
  expect(s.files[0]!.rows[found.line]).toBe("+b1");
  expect(found.search).toEqual({ typing: false, text: "", query: "b1" });
  expect(s.files[0]!.rows[reduce(found, "n").line]).toBe("+b1"); // the only match: wraps to itself
  // smartcase: an uppercase letter makes the search case-sensitive
  expect(typed(s, "-A").note).toContain("not found");
  const b = typed(s, "+b");
  expect(s.files[0]!.rows[b.line]).toBe("+b0");
  expect(s.files[0]!.rows[reduce(b, "n").line]).toBe("+b1");
  expect(s.files[0]!.rows[reduce(reduce(b, "n"), "N").line]).toBe("+b0");
  expect(s.files[0]!.rows[reduce(b, "N").line]).toBe("+b2"); // wraps backwards
  expect(reduce(reduce(s, "/"), "escape").search.typing).toBe(false);
  expect(reduce(reduce(reduce(s, "/"), "type:x"), "backspace").search.text).toBe("");
  expect(reduce(s, "n").note).toBe("No previous search");
});
