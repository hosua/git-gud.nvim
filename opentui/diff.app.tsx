// The diff viewer as a `ui.app` window (lua/git-gud/diff.lua): args arrive as one object, the
// legend and the danger title go over the app's rpc, the worktree-changed hook is a Lua handler.
// The `run` entry (diff.tsx) stays for cores without ui.app.
import { useApp } from "opentui-nvim/app";
import { useMemo } from "react";
import { App } from "./src/App.tsx";
import type { Mode, Options } from "./src/git.ts";

export default function main() {
  const app = useApp();
  const a = app.args as { mode?: Mode; cwd?: string; target?: string; paths?: string[] };
  // stable identity: App reloads whenever `start` changes
  const start: Options = useMemo(
    () => ({ cwd: a.cwd ?? process.cwd(), mode: a.mode ?? "diff", paths: a.paths ?? [], target: a.target }),
    [],
  );
  if (start.target?.startsWith("-")) throw Error("Target must not start with '-'");
  const host = useMemo(
    () => ({
      rpc: app.rpc,
      setTitle: app.setTitle,
      changed: () => {
        app.call("changed").catch(() => {});
      },
    }),
    [app.rpc, app.setTitle, app.call],
  );
  return <App start={start} quit={() => app.close("quit")} theme={app.theme} host={host} />;
}
