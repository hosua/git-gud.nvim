import { openSync } from "node:fs";
import { ReadStream } from "node:tty";
import { createCliRenderer } from "@opentui/core";
import { createRoot } from "@opentui/react";
import { DEFAULT_THEME, themeFromMessage } from "opentui-nvim/theme";
import { App } from "./src/App.tsx";
import { type Options, parseArgs } from "./src/git.ts";

const theme = process.env.GIT_GUD_THEME ? themeFromMessage(JSON.parse(process.env.GIT_GUD_THEME)) : DEFAULT_THEME;
export async function main(args: string[]) {
  const opts = parseArgs(args);
  let stdin: ReadStream | undefined;
  // As in lazydiff-tui: after consuming a piped patch, use the controlling
  // terminal for keys. A dash-prefixed target is never treated as a ref.
  if (opts.mode === "patch" && !opts.target && opts.text === undefined && !process.stdin.isTTY) {
    opts.text = await Bun.stdin.text();
    stdin = new ReadStream(openSync("/dev/tty", "r"));
  }
  const renderer = await createCliRenderer({ exitOnCtrlC: true, stdin });
  return new Promise<number>((done) => {
    renderer.once("destroy", () => {
      stdin?.destroy();
      done(0);
    });
    createRoot(renderer).render(<App start={opts} quit={() => renderer.destroy()} theme={theme} />);
  });
}
