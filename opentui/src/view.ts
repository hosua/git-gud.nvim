import { fit, type Row } from "opentui-nvim/rows";
import { type Theme, tokenColor } from "opentui-nvim/theme";
import { bindings, type State } from "./model.ts";

export function rows(
  s: State,
  w: number,
  h: number,
  theme: Theme,
  mode: string,
  label: string,
  message: string,
  writable: boolean,
  helpPage = 0,
): Row[] {
  const k = theme.tokens;
  const f = s.files[s.file];
  const single = (t: string, fg = k.fg) => [{ t, fg }];
  if (s.dialog === "confirm") {
    const scope = s.panel === "files" ? "file" : s.anchor === null ? "hunk" : "selected lines";
    return [
      single(`${mode === "staged" ? "Unstage" : "Discard unstaged changes in"} ${scope}?`, k.danger),
      single(f?.path ?? ""),
      single("Default: No", k.desc),
    ];
  }
  if (s.dialog === "help") {
    const keys = bindings({ ...s, dialog: "" }, mode, writable);
    const pageSize = Math.max(1, h - 1),
      pages = Math.ceil(keys.length / pageSize),
      page = helpPage % pages;
    return [
      single(`Keys (${page + 1}/${pages})`, k.title),
      ...keys.slice(page * pageSize, (page + 1) * pageSize).map((v) => [
        { t: `${v.label ?? v.key} `, fg: k.key },
        { t: v.desc, fg: k.desc },
      ]),
    ];
  }
  const filesWidth = w >= 98 ? Math.min(35, Math.floor(w / 3)) : s.panel === "files" ? w : 0;
  const diffWidth = w - filesWidth;
  const out: Row[] = [];
  const count = Math.max(1, h - 2);
  const fileTop = Math.max(0, s.file - count + 1),
    lineTop = Math.max(0, s.line - count + 1);
  const panes = (left: Row, right: Row) => [...fit(left, filesWidth), ...fit(right, diffWidth)];
  out.push(
    panes(
      single(`${s.panel === "files" ? "▸ " : ""}Files`, k.section),
      single(`${s.panel === "diff" ? "▸ " : ""}Diff  ${f?.path ?? ""}`, k.section),
    ),
  );
  for (let n = 0; n < count; n++) {
    const item = s.files[fileTop + n];
    const left = item ? `${fileTop + n === s.file ? "▸" : " "} ${item.status} ${item.path} +${item.additions} -${item.deletions}` : "";
    const i = lineTop + n,
      r = f?.rows[i];
    let right = r ?? "";
    if (!r && n === 0)
      right = !f
        ? message || "No changes"
        : f.status === "B"
          ? "Binary file"
          : f.status === "U"
            ? "Unresolved conflict"
            : f.status === "R"
              ? "Renamed file"
              : "Metadata change";
    const mark = s.anchor !== null && i >= Math.min(s.anchor, s.line) && i <= Math.max(s.anchor, s.line);
    const active = r !== undefined && s.panel === "diff" && (i === s.line || mark);
    const color = right.startsWith("@@")
      ? tokenColor(theme, "hunk", "section")
      : right.startsWith("+")
        ? tokenColor(theme, "add", "ok")
        : right.startsWith("-")
          ? tokenColor(theme, "remove", "danger")
          : k.fg;
    out.push(
      panes(
        [
          {
            t: left,
            fg: item && fileTop + n === s.file ? k.select_fg : tokenColor(theme, "change", "label"),
            bg: item && fileTop + n === s.file ? k.select_bg : undefined,
          },
        ],
        [
          {
            t: `${active ? "▸" : " "} ${right.replace(/\t/g, "    ")}`,
            fg: active ? k.select_fg : color,
            bg: active ? k.select_bg : undefined,
          },
        ],
      ),
    );
  }
  const hunk = f?.hunks.findLastIndex((n) => n <= s.line) ?? -1;
  out.push(
    fit(
      single(
        message ||
          (s.search.typing ? `/${s.search.text}▏` : "") ||
          s.note ||
          `${label}  ${f ? s.file + 1 : 0}/${s.files.length} files  ${hunk + 1}/${f?.hunks.length ?? 0} hunks${s.anchor !== null ? "  SELECT" : ""}`,
        k.desc,
      ),
      w,
    ),
  );
  return out;
}
