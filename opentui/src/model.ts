import type { FileDiff } from "./patch";
export const initial = (files: FileDiff[]) => ({
  files,
  file: 0,
  line: 0,
  anchor: null as number | null,
  panel: "diff" as "files" | "diff",
  dialog: "" as "" | "confirm" | "help",
  // A first `g` waits for the second one (gg).
  pending: "" as "" | "g",
  // `/` types into `query` until Enter or Esc; n and N then walk the matches.
  search: { typing: false, text: "", query: "" },
  note: "",
});
export type State = ReturnType<typeof initial>;
const clamp = (n: number, max: number) => Math.max(0, Math.min(n, max - 1));
const norm = (t: string, smart: string) => (smart === smart.toLowerCase() ? t.toLowerCase() : t);
// Next match after the cursor (or before it), wrapping at the ends. The
// diff panel searches the rows of the file, the files panel its paths.
function find(s: State, dir: 1 | -1): State {
  const q = s.search.query;
  if (!q) return { ...s, note: "No previous search" };
  const file = s.files[s.file];
  const list = s.panel === "files" ? s.files.map((f) => f.path) : (file?.rows ?? []);
  const from = s.panel === "files" ? s.file : s.line;
  for (let d = 1; d <= list.length; d++) {
    const i = (((from + dir * d) % list.length) + list.length) % list.length;
    if (norm(list[i]!, q).includes(norm(q, q))) {
      return { ...s, note: "", ...(s.panel === "files" ? { file: i, line: 0, anchor: null } : { line: i }) };
    }
  }
  return { ...s, note: `Pattern not found: ${q}` };
}
export function reduce(s: State, key: string): State {
  if (s.search.typing) {
    const t = s.search;
    if (key === "escape") return { ...s, search: { ...t, typing: false, text: "" } };
    if (key === "return") return find({ ...s, search: { typing: false, text: "", query: t.text } }, 1);
    if (key === "backspace") return { ...s, search: { ...t, text: [...t.text].slice(0, -1).join("") } };
    if (key.startsWith("type:")) return { ...s, search: { ...t, text: t.text + key.slice(5) } };
    return s;
  }
  const pending = s.pending;
  s = { ...s, pending: "", note: "" };
  const file = s.files[s.file];
  const fileAt = (i: number) => ({ ...s, file: clamp(i, s.files.length), line: 0, anchor: null });
  if (key === "/") return { ...s, search: { ...s.search, typing: true, text: "" } };
  if (key === "n" || key === "N") return find(s, key === "n" ? 1 : -1);
  if (key === "g") return pending === "g" ? first(s) : { ...s, pending: "g" };
  if (key === "G") return last(s);
  if (key === "tab" || key === "0" || key === "1")
    return { ...s, panel: key === "1" || (key === "tab" && s.panel === "diff") ? "files" : "diff", anchor: null };
  if (key === "]") return fileAt(s.file + 1);
  if (key === "[") return fileAt(s.file - 1);
  if (!file) return s;
  if (key === "j" || key === "k") {
    const d = key === "j" ? 1 : -1;
    return s.panel === "files" ? fileAt(s.file + d) : { ...s, line: clamp(s.line + d, file.rows.length) };
  }
  if (key === "{" || key === "}" || key === "J" || key === "K" || key === "C-d" || key === "C-u" || key === "S-down" || key === "S-up") {
    const forward = key === "}" || key === "J" || key === "C-d" || key === "S-down";
    // Headers: the files panel steps through files, the diff through hunks.
    if (s.panel === "files" && key !== "}" && key !== "{") return fileAt(s.file + (forward ? 1 : -1));
    const next = forward ? file.hunks.find((n) => n > s.line) : file.hunks.findLast((n) => n < s.line);
    if (next !== undefined) return { ...s, line: next, panel: "diff" };
    const i = s.file + (forward ? 1 : -1);
    if (s.files[i]) return { ...fileAt(i), panel: "diff", line: forward ? 0 : (s.files[i]!.hunks.at(-1) ?? 0) };
  }
  if (key === "V") return { ...s, anchor: s.anchor === null ? s.line : null };
  return s;
}
const first = (s: State): State => (s.panel === "files" ? { ...s, file: 0, line: 0, anchor: null } : { ...s, line: 0 });
const last = (s: State): State =>
  s.panel === "files"
    ? { ...s, file: Math.max(0, s.files.length - 1), line: 0, anchor: null }
    : { ...s, line: Math.max(0, (s.files[s.file]?.rows.length ?? 1) - 1) };
export interface Key {
  key: string;
  desc: string;
  action: string;
  /** What the legend shows when it differs from the key name (gg, <C-d>). */
  label?: string;
  /** Other keys that do the same job; each one is dispatched under its own name. */
  also?: string[];
}
export function bindings(s: State, mode: string, writable = true): Key[] {
  const keys: Key[] = [];
  const add = (key: string, desc: string, action = key, label?: string, also?: string[]) => keys.push({ key, desc, action, label, also });
  if (s.search.typing) {
    add("return", "search");
    add("escape", "cancel");
    add("backspace", "delete");
    return keys;
  }
  if (s.dialog === "confirm") {
    add("y", "confirm", "discard");
    add("n", "cancel", "cancel");
    add("return", "cancel", "cancel");
    add("escape", "cancel", "cancel");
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
    // Rule 07 header jumps. In the diff a header is a hunk, in the files panel a file.
    add("}", "next hunk", "}", "}/J/<C-d>/S-down", ["J", "C-d", "S-down"]);
    add("{", "prev hunk", "{", "{/K/<C-u>/S-up", ["K", "C-u", "S-up"]);
    add("]", "next file");
    add("[", "prev file");
    add("g", "first", "g", "gg");
    add("G", "last");
    add("/", "search");
    add("n", "next match");
    add("N", "prev match");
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
