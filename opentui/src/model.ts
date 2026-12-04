import type { FileDiff } from "./patch";
export const initial = (files: FileDiff[]) => ({
  files,
  file: 0,
  line: 0,
  anchor: null as number | null,
  panel: "diff" as "files" | "diff",
  dialog: "" as "" | "confirm" | "help",
});
export type State = ReturnType<typeof initial>;
const clamp = (n: number, max: number) => Math.max(0, Math.min(n, max - 1));
export function reduce(s: State, key: string): State {
  const file = s.files[s.file];
  const fileAt = (i: number) => ({ ...s, file: clamp(i, s.files.length), line: 0, anchor: null });
  if (key === "tab" || key === "0" || key === "1")
    return { ...s, panel: key === "1" || (key === "tab" && s.panel === "diff") ? "files" : "diff", anchor: null };
  if (key === "]") return fileAt(s.file + 1);
  if (key === "[") return fileAt(s.file - 1);
  if (!file) return s;
  if (key === "j" || key === "k") {
    const d = key === "j" ? 1 : -1;
    return s.panel === "files" ? fileAt(s.file + d) : { ...s, line: clamp(s.line + d, file.rows.length) };
  }
  if (key === "{" || key === "}") {
    const next = key === "}" ? file.hunks.find((n) => n > s.line) : file.hunks.findLast((n) => n < s.line);
    if (next !== undefined) return { ...s, line: next, panel: "diff" };
    const i = s.file + (key === "}" ? 1 : -1);
    if (s.files[i]) return { ...fileAt(i), panel: "diff", line: key === "}" ? 0 : (s.files[i]!.hunks.at(-1) ?? 0) };
  }
  if (key === "V") return { ...s, anchor: s.anchor === null ? s.line : null };
  return s;
}
interface Key {
  key: string;
  desc: string;
  action: string;
}
export function bindings(s: State, mode: string, writable = true): Key[] {
  const keys: Key[] = [];
  const add = (key: string, desc: string, action = key) => keys.push({ key, desc, action });
  if (s.dialog === "confirm") {
    add("y", "confirm", "discard");
    add("n", "cancel");
    add("return", "cancel", "n");
    add("escape", "cancel", "n");
    return keys;
  }
  if (s.dialog === "help") {
    add("j", "next page", "page");
    add("?", "back");
    add("escape", "back", "?");
    add("q", "close");
    return keys;
  }
  add("tab", "panel");
  add("1", "files");
  add("0", "diff");
  add("?", "keys");
  if (s.files.length) {
    add("j", "down");
    add("k", "up");
    add("down", "down", "j");
    add("up", "up", "k");
    add("}", "next hunk");
    add("{", "prev hunk");
    add("]", "next file");
    add("[", "prev file");
    const scope = s.panel === "files" ? "file" : s.anchor !== null ? "lines" : "hunk";
    if (s.panel === "diff") add("V", "select lines");
    if (writable) {
      if (mode !== "staged") {
        add("s", `stage ${scope}`);
        add("S", "stage file");
      }
      if (mode === "staged" || mode === "worktree") add("u", `unstage ${scope}`);
      add("x", `${mode === "staged" ? "unstage" : "discard"} ${scope}`);
    }
    if (mode !== "patch") add("e", "edit");
    add("y", `yank ${scope}`);
  }
  if (writable) add("i", mode === "staged" ? "unstaged" : "staged");
  add("R", "reload");
  add("q", "close");
  return keys;
}
