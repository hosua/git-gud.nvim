import { appendFileSync } from "node:fs";

// Inside Neovim the window border is Neovim's, so the app cannot colour its
// title. It appends one JSON line per change to $GIT_GUD_TITLE_FILE and the
// plugin retitles the float (lua/git-gud/diff.lua). Standalone: no file, no-op.
export function publishTitle(title: string, danger: boolean, file = process.env.GIT_GUD_TITLE_FILE): boolean {
  if (!file) return false;
  try {
    appendFileSync(file, `${JSON.stringify({ title, danger })}\n`);
    return true;
  } catch {
    return false;
  }
}
