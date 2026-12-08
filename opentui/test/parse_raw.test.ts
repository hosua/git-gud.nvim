import { expect, test } from "bun:test";
import { parse } from "../src/patch.ts";

const one = "diff --git a/a.txt b/a.txt\nindex 1..2 100644\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-x\n+y\n";
const two = "diff --git a/b.txt b/b.txt\nindex 3..4 100644\n--- a/b.txt\n+++ b/b.txt\n@@ -1,2 +1,2 @@\n k\n-p\n+q\n";

test("each file's raw patch is its own bytes, one slice of the text", () => {
  const files = parse(one + two);
  expect(files.map((f) => f.path)).toEqual(["a.txt", "b.txt"]);
  expect(files[0]!.raw).toBe(one);
  expect(files[1]!.raw).toBe(two);
});

test("a patch without a final newline keeps the newline git apply needs", () => {
  const files = parse((one + two).slice(0, -1));
  expect(files[1]!.raw).toBe(two);
});

test("text before the first file header is not part of any raw patch", () => {
  const files = parse(`From: someone\n\n${one}${two}`);
  expect(files[0]!.raw).toBe(one);
  expect(files[1]!.raw).toBe(two);
});

test("an empty text has no files", () => {
  expect(parse("")).toEqual([]);
});
