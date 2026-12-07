import { useKeyboard, useTerminalDimensions } from "@opentui/react";
import { footerKey, keyName, noRpc, Rows, publishLegend, type Theme, Window } from "opentui-nvim";
import { useEffect } from "react";
import type { Host } from "./App.tsx";
import { bindings, type State } from "./model.ts";
import { publishTitle } from "./title.ts";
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
  /** Every key by name, unresolved: the owner of the state decides what it means when its turn comes. */
  onRaw?: (name: string) => void;
  /** Set when a ui.app host runs the screen: legend and title go over its rpc, not files. */
  host?: Host;
}) {
  const { width: w, height: h } = useTerminalDimensions();
  const keys = bindings(p.state, p.mode, p.writable);
  const legend = keys.map((k) => ({
    ...k,
    key: footerKey(k.label ?? (k.key === "return" ? "enter" : k.key === "escape" ? "Esc" : k.key)),
    priority:
      k.action === "cancel" || ["q", "?", "s", "u", "x"].includes(k.key) ? 0 : ["g", "G", "/", "n", "N", "}", "{"].includes(k.key) ? 2 : 1,
  }));
  const title = p.state.dialog === "confirm" ? (p.mode === "staged" ? "Confirm unstage" : "Confirm discard") : "Git diff";
  const danger = p.state.dialog === "confirm";
  const setTitle = p.host?.setTitle;
  useEffect(() => {
    if (setTitle) setTitle(title, { danger });
    else publishTitle(title, danger);
  }, [title, danger, setTitle]);
  // Under a ui.app host the Window sends the legend over RPC; the legend file ($OPENTUI_NVIM_LEGEND,
  // set by the core's term.open) is only for the `run` path and is never written on the app path.
  const legendKey = JSON.stringify(legend.map((v) => [v.key, v.desc]));
  // biome-ignore lint/correctness/useExhaustiveDependencies: `legendKey` is the content of `legend`
  useEffect(() => {
    if (!p.host) publishLegend(legend.map((v) => [v.key, v.desc]));
  }, [legendKey, p.host]);
  useKeyboard((e) => {
    const name = keyName(e);
    if (!name) return;
    if (p.onRaw) {
      p.onRaw(name);
      return;
    }
    const k = keys.find((v) => v.key === name || v.also?.includes(name));
    if (k) p.onKey(name === k.key ? k.action : name);
  });
  return (
    <Window
      title={title}
      size={{ w, h }}
      theme={p.theme}
      rpc={p.host?.rpc ?? rpc}
      legend={legend}
      chrome={p.host ? undefined : !process.env.OPENTUI_NVIM_LEGEND}
      danger={danger}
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
