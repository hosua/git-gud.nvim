import { expect, test } from "bun:test";
import { mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { testRender } from "@opentui/react/test-utils";
import { footerKey } from "opentui-nvim";
import { DEFAULT_THEME } from "opentui-nvim/theme";
import { act } from "react";
import { bindings, initial } from "../src/model";
import { parse } from "../src/patch";
import { Screen } from "../src/Screen";

const patch = "diff --git a/file b/file\n--- a/file\n+++ b/file\n@@ -1 +1 @@\n-old\n+new\n";
for (const [name, text, width, message] of [
  ["wide", patch, 105, ""],
  ["narrow", patch, 56, ""],
  ["empty", "", 56, ""],
  ["loading", "", 56, "Loading diff…"],
  ["error", "", 56, "bad revision"],
  ["small", patch, 24, ""],
] as const)
  test(`frame: ${name}`, async () => {
    const r = await testRender(
      <Screen state={initial(parse(text))} theme={DEFAULT_THEME} message={message} mode="diff" label="diff HEAD" onKey={() => {}} />,
      { width, height: 10 },
    );
    try {
      await act(async () => {
        await r.renderOnce();
      });
      expect(r.captureCharFrame().replace(/ +$/gm, "")).toMatchSnapshot();
    } finally {
      await act(async () => r.renderer.destroy());
    }
  });

test("every footer entry dispatches its advertised action; an unlisted key does nothing", async () => {
  const state = initial(parse(patch)),
    actions: string[] = [];
  const keys = bindings(state, "diff");
  const r = await testRender(
    <Screen state={state} theme={DEFAULT_THEME} mode="diff" label="diff" message="" onKey={(key) => actions.push(key)} />,
    { width: 600, height: 10 },
  );
  try {
    await act(async () => {
      await r.renderOnce();
    });
    const footer = r.captureCharFrame().trimEnd().split("\n").at(-1)!;
    const names: Record<string, string> = { up: "ARROW_UP", down: "ARROW_DOWN", tab: "TAB" };
    const icons: Record<string, string> = { up: "↑", down: "↓", tab: "⇥" };
    for (const k of keys) {
      expect(footer).toContain(`${k.label ? footerKey(k.label) : (icons[k.key] ?? k.key)} ${k.desc}`);
      await act(async () => r.mockInput.pressKey(names[k.key] ?? k.key));
    }
    await act(async () => r.mockInput.pressKey("t"));
    expect(actions).toEqual(keys.map((k) => k.action));
  } finally {
    await act(async () => r.renderer.destroy());
  }
});

test("a confirm publishes a danger title for the Neovim float, other states a plain one", async () => {
  const file = join(mkdtempSync(join(tmpdir(), "gg-title-")), "title");
  process.env.GIT_GUD_TITLE_FILE = file;
  try {
    for (const dialog of ["", "confirm", ""] as const) {
      const r = await testRender(
        <Screen state={{ ...initial(parse(patch)), dialog }} theme={DEFAULT_THEME} mode="diff" label="diff" message="" onKey={() => {}} />,
        { width: 60, height: 10 },
      );
      await act(async () => {
        await r.renderOnce();
      });
      await act(async () => r.renderer.destroy());
    }
    const lines = readFileSync(file, "utf8")
      .trim()
      .split("\n")
      .map((l) => JSON.parse(l));
    expect(lines).toEqual([
      { title: "Git diff", danger: false },
      { title: "Confirm discard", danger: true },
      { title: "Git diff", danger: false },
    ]);
  } finally {
    delete process.env.GIT_GUD_TITLE_FILE;
  }
});
