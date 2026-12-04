import { expect, test } from "bun:test";
import { testRender } from "@opentui/react/test-utils";
import { DEFAULT_THEME } from "opentui-nvim/theme";
import { act } from "react";
import { initial } from "../src/model";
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
      expect(r.captureCharFrame()).toMatchSnapshot();
    } finally {
      r.renderer.destroy();
    }
  });
