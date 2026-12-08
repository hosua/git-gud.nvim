// Adapted from lazydiff-tui/core-ui's parseDiff: count both sides of a hunk
// so a source line beginning with --- cannot be mistaken for a file header.
// Keep the original bytes (including tabs, CR and EOF markers) for git apply.
export interface FileDiff {
  path: string;
  status: string;
  raw: string;
  header: string[];
  rows: string[];
  hunks: number[];
  numbers: number[];
  additions: number;
  deletions: number;
}
const HUNK = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/;
// Git C-quotes unusual paths even with core.quotepath=false. Raw patch
// headers stay untouched. Decode the path for display and editor argv only.
function pathText(field: string) {
  if (!field.startsWith('"')) return field;
  const escapes: Record<string, string> = { a: "\x07", b: "\b", t: "\t", n: "\n", v: "\v", f: "\f", r: "\r", '"': '"', "\\": "\\" };
  return field
    .slice(1, -1)
    .replace(/\\([abtnvfr"\\]|[0-7]{3})/g, (_, c: string) => escapes[c] ?? String.fromCharCode(Number.parseInt(c, 8)));
}
export function parse(text: string): FileDiff[] {
  const files: FileDiff[] = [];
  let file: FileDiff | undefined;
  let old = 0,
    next = 0,
    number = 1;
  const lines = text.split("\n");
  if (lines.at(-1) === "") lines.pop();
  // `raw` is one slice of the text per file, cut where the next file starts. Building it with `+=` per
  // line made a rope of thousands of small strings (and a flat copy of each when it was first read).
  let start = 0,
    at = 0;
  const seal = (f: FileDiff | undefined, end: number) => {
    if (f) f.raw = text.slice(start, end) + (end > text.length ? "\n" : "");
  };
  for (const [i, line] of lines.entries()) {
    const gitHeader = /^diff --(?:git |cc |combined )/.test(line);
    const plainHeader = line.startsWith("--- ") && lines[i + 1]?.startsWith("+++ ") && old === 0 && next === 0;
    if (gitHeader || (plainHeader && (!file || file.hunks.length))) {
      const name = line
        .replace(/^diff --(?:cc|combined) /, "")
        .replace(/^diff --git a\/(.+) b\/\1$/, "$1")
        .replace(/^diff --git a\/(.*?) b\/.*$/, "$1");
      seal(file, at);
      start = at;
      file = { path: name, status: "M", raw: "", header: [], rows: [], hunks: [], numbers: [], additions: 0, deletions: 0 };
      files.push(file);
      old = next = 0;
    }
    at += line.length + 1;
    if (!file) {
      start = at;
      continue;
    }
    const m = HUNK.exec(line);
    if (m) {
      old = Number(m[2] ?? 1);
      next = Number(m[4] ?? 1);
      number = Number(m[3]);
      file.hunks.push(file.rows.length);
    }
    if (file.hunks.length) {
      file.rows.push(line);
      file.numbers.push(Math.max(1, number));
      if (line[0] === "+") file.additions++;
      if (line[0] === "-") file.deletions++;
      if (line[0] === " " || line[0] === "-") old--;
      if (line[0] === " " || line[0] === "+") {
        next--;
        number++;
      }
    } else {
      file.header.push(line);
      if (line.startsWith("--- ") || line.startsWith("+++ ")) {
        const path = pathText(line.slice(4).split("\t")[0] ?? "");
        if (path !== "/dev/null") file.path = path.replace(/^[ab]\//, "");
      }
      if (line.startsWith("new file mode") || line === "--- /dev/null") file.status = "A";
      if (line.startsWith("deleted file mode") || line === "+++ /dev/null") file.status = "D";
      if (line.startsWith("rename to ")) {
        file.status = "R";
        file.path = pathText(line.slice(10));
      }
      if (line.startsWith("GIT binary patch") || line.startsWith("Binary files")) file.status = "B";
      if (/^diff --(?:combined|cc) /.test(line)) file.status = "U";
    }
  }
  seal(file, at);
  return files;
}

// On a forward apply, an unselected removal stays as context and an
// unselected addition disappears. For git apply -R the roles are reversed.
export function selection(file: FileDiff, line: number, anchor: number | null, reverse: boolean): string {
  if (!file.hunks.length) throw Error("No text hunk; select the whole file");
  const h = file.hunks.findLastIndex((start) => start <= line);
  const lo = anchor === null ? file.hunks[h]! : Math.min(line, anchor);
  const hi = anchor === null ? (file.hunks[h + 1] ?? file.rows.length) - 1 : Math.max(line, anchor);
  let delta = 0,
    changed = false;
  const output: string[] = [];
  for (const [i, start] of file.hunks.entries()) {
    const end = file.hunks[i + 1] ?? file.rows.length;
    if (start > hi || end <= lo) continue;
    const m = HUNK.exec(file.rows[start]!)!;
    const body: string[] = [];
    let old = 0,
      next = 0,
      touched = false;
    // A "\ No newline" row belongs to the row before it, whatever happens to
    // that row. Keep it as a flag so it follows the line it describes.
    const rows: { row: string; n: number; marker?: string }[] = [];
    for (let n = start + 1; n < end; n++) {
      const row = file.rows[n]!;
      if (row[0] === "\\") {
        if (rows.length) rows.at(-1)!.marker = row;
      } else rows.push({ row, n });
    }
    // `own` rows exist in the file the patch is applied to; they stay as
    // context unless selected. The other side only exists if selected.
    const own = reverse ? "+" : "-";
    const items: { row: string; marker?: string; inResult: boolean; convert: boolean }[] = [];
    for (const { row, n, marker } of rows) {
      const sign = row[0];
      if (sign !== "-" && sign !== "+") items.push({ row, marker, inResult: true, convert: false });
      else if (n >= lo && n <= hi) {
        touched = true;
        items.push({ row, marker, inResult: sign !== own, convert: false });
      } else if (sign === own) items.push({ row: ` ${row.slice(1)}`, marker, inResult: true, convert: true });
    }
    for (const [i, it] of items.entries()) {
      // A line without a final newline can only be the last line of the
      // result. If more lines follow it in the result it gains its newline.
      // A line that exists in the file needs a -/+ pair to say so; a selected
      // line from the other side simply drops its marker.
      if (it.marker && it.inResult && items.slice(i + 1).some((x) => x.inResult)) {
        const text = it.row.slice(1);
        if (it.convert) {
          body.push(...(reverse ? [`-${text}`, `+${text}`, it.marker] : [`-${text}`, it.marker, `+${text}`]));
          old++;
          next++;
        } else if (it.row[0] === "-" || it.row[0] === "+") {
          body.push(it.row);
          if (it.row[0] !== "+") old++;
          if (it.row[0] !== "-") next++;
        } else throw Error("Select the whole file: partial selection around a missing final newline");
        continue;
      }
      body.push(it.row);
      if (it.marker) body.push(it.marker);
      if (it.row[0] !== "+") old++;
      if (it.row[0] !== "-") next++;
    }
    if (!touched) continue;
    changed = true;
    const base = Number(m[reverse ? 3 : 1]);
    const other = base + delta + ((reverse ? next : old) === 0 ? 1 : 0) - ((reverse ? old : next) === 0 ? 1 : 0);
    output.push(`@@ -${reverse ? other : base},${old} +${reverse ? base : other},${next} @@`);
    for (const r of body) output.push(r);
    delta += reverse ? old - next : next - old;
  }
  if (!changed) throw Error("No changed lines selected");
  if (file.status === "R" || file.header.some((l) => /^(old mode|new mode|copy from)/.test(l)))
    throw Error("Select the whole file for metadata changes");
  let header = file.header;
  // Leaving lines in a partially deleted file (or unstaging some lines of a
  // newly added file) is a modification, not a deletion/creation.
  if (
    anchor !== null &&
    ((file.status === "D" && !reverse) || (file.status === "A" && reverse)) &&
    file.rows.some((r, n) => (r.startsWith("-") || r.startsWith("+")) && (n < lo || n > hi))
  ) {
    if (
      !header.includes(`--- a/${file.path}`) &&
      !header.includes(`+++ b/${file.path}`) &&
      !header.includes(`--- a/${file.path}\t`) &&
      !header.includes(`+++ b/${file.path}\t`)
    )
      throw Error("Select the whole file for a quoted path");
    header = [`--- a/${file.path}\t`, `+++ b/${file.path}\t`];
  }
  return [...header, ...output, ""].join("\n");
}
