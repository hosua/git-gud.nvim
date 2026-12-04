import { useKeyboard, useTerminalDimensions } from "@opentui/react";
import { footerKey, keyName, noRpc, Rows, type Theme, usePublishLegend, Window } from "opentui-nvim";
import { bindings, type State } from "./model.ts";
import { rows } from "./view.ts";

const rpc = noRpc();
export function Screen(p: {
  state: State;
  theme: Theme;
  mode: string;
  label: string;
  message: string;
  writable?: boolean;
  helpPage?: number;
  onKey: (action: string) => void;
}) {
  const { width: w, height: h } = useTerminalDimensions();
  const keys = bindings(p.state, p.mode, p.writable);
  const legend = keys.map((k) => ({
    ...k,
    key: footerKey(k.key === "return" ? "enter" : k.key === "escape" ? "Esc" : k.key),
    priority: ["q", "?", "s", "u", "x", "n"].includes(k.key) ? 0 : 1,
  }));
  usePublishLegend(legend.map((v) => [v.key, v.desc]));
  useKeyboard((e) => {
    const k = keys.find((v) => v.key === keyName(e));
    if (k) p.onKey(k.action);
  });
  return (
    <Window
      title={p.state.dialog === "confirm" ? (p.mode === "staged" ? "Confirm unstage" : "Confirm discard") : "Git diff"}
      size={{ w, h }}
      theme={p.theme}
      rpc={rpc}
      legend={legend}
      chrome={!process.env.OPENTUI_NVIM_LEGEND}
      danger={p.state.dialog === "confirm"}
    >
      {(size) => (
        <Rows
          tc={p.theme.truecolor}
          rows={rows(p.state, size.w, size.h, p.theme, p.mode, p.label, p.message, p.writable ?? true, p.helpPage)}
        />
      )}
    </Window>
  );
}
