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
