import { openSync, realpathSync } from "node:fs";
import { isAbsolute, relative, resolve as resolve_ } from "node:path";
import { ReadStream } from "node:tty";
import { createCliRenderer } from "@opentui/core";
import { createRoot, useRenderer } from "@opentui/react";
import { DEFAULT_THEME, themeFromMessage } from "opentui-nvim/theme";
import { useEffect, useRef, useState } from "react";
import { chosen, load, mutate, type Options, parseArgs, repoRoot, writable } from "./src/git.ts";
import { bindings, initial, reduce, type State } from "./src/model.ts";
import { Screen } from "./src/Screen.tsx";

const theme = process.env.GIT_GUD_THEME ? themeFromMessage(JSON.parse(process.env.GIT_GUD_THEME)) : DEFAULT_THEME;
const modeOf = (o: Options) => (o.mode === "diff" && o.target === "HEAD" ? "worktree" : o.mode);
function App({ start, quit }: { start: Options; quit: () => void }) {
  const renderer = useRenderer();
  const [opts, setOpts] = useState(start);
  const [s, setState] = useState(initial([]));
  const [message, say] = useState("Loading diff…");
  const [helpPage, page] = useState(0);
  // Keys can arrive faster than React renders (paste, macro, key repeat). The
  // latest state lives in refs and every key runs in order on a queue, so a key
  // always sees what the keys before it produced and never a stale render.
  const cur = useRef(s);
  const optsRef = useRef(start);
  const queue = useRef<Promise<void>>(Promise.resolve());
  const apply = (n: State) => {
    cur.current = n;
    setState(n);
  };
  const use = (o: Options) => {
    optsRef.current = o;
    setOpts(o);
  };
  async function refresh(o: Options, previous: State) {
    const files = await load(o);
    const old = previous.files[previous.file];
    const match = files.findIndex((f) => f.path === old?.path);
    const file = match < 0 ? Math.max(0, Math.min(previous.file, files.length - 1)) : match;
    apply({
      ...initial(files),
      file,
      panel: previous.panel,
      line: match < 0 ? 0 : Math.max(0, Math.min(previous.line, (files[file]?.rows.length ?? 1) - 1)),
      search: { ...initial([]).search, query: previous.search.query },
    });
    use(o);
  }
  useEffect(() => {
    let active = true;
    queue.current = queue.current.then(async () => {
      try {
        const files = await load(start);
        if (active) {
          apply(initial(files));
          say("");
        }
      } catch (e) {
        if (active) say(String(e));
      }
    });
    return () => {
      active = false;
    };
  }, [start]);
  // The action a raw key means in the state the queue has reached.
  function resolve(name: string): string | undefined {
    const o = optsRef.current;
    const k = bindings(cur.current, modeOf(o), writable(o)).find((v) => v.key === name || v.also?.includes(name));
    if (k) return name === k.key ? k.action : name;
    if (cur.current.search.typing) {
      if (name === "space") return "type: ";
      if ([...name].length === 1) return `type:${name}`;
    }
  }
  function onKey(name: string) {
    queue.current = queue.current.then(async () => {
      const action = resolve(name);
      if (action) await run(action);
    });
  }
  async function run(key: string) {
    let s = cur.current;
    const opts = optsRef.current;
    try {
      if (s.pending && key !== "g") {
        s = { ...s, pending: "" };
        apply(s);
      }
      if (key === "q") {
        quit();
        return;
      }
      if (key === "?" || key === "x" || key === "cancel") {
        apply({ ...s, dialog: key === "x" ? "confirm" : key === "?" && s.dialog !== "help" ? "help" : "" });
        page(0);
        return;
      }
      if (key === "page") {
        page((n) => n + 1);
        return;
      }
      if (key === "R" || key === "i") {
        const o: Options = key === "R" ? opts : { ...opts, target: undefined, mode: opts.mode === "staged" ? "diff" : "staged" };
        await refresh(o, s);
        say("");
        return;
      }
      if (key === "discard" || key === "s" || key === "S" || key === "u") {
        apply({ ...s, dialog: "" });
        await mutate(opts, s, key === "discard" ? "x" : key);
        await refresh(opts, cur.current);
        say(key === "discard" && opts.mode !== "staged" ? "Discarded" : key === "u" || key === "discard" ? "Unstaged" : "Staged");
        return;
      }
      if (key === "y") {
        if (!renderer.copyToClipboardOSC52(chosen(s))) throw Error("Terminal clipboard unavailable");
        say("Patch copied");
        return;
      }
      if (key === "e") {
        const f = s.files[s.file]!;
        const root = await repoRoot(opts.cwd);
        const path = realpathSync(resolve_(root, f.path)),
          rel = relative(root, path);
        if (rel === ".." || rel.startsWith("../") || isAbsolute(rel)) throw Error("File is outside the worktree");
        await renderer.suspend();
        try {
          const editor = process.env.EDITOR || "vi";
          const code = await Bun.spawn([editor, `+${f.numbers[s.line] ?? 1}`, "--", path], {
            stdin: "inherit",
            stdout: "inherit",
            stderr: "inherit",
            cwd: root,
          }).exited;
          if (code) throw Error(`Editor exited ${code}`);
        } finally {
          await renderer.resume();
        }
        await refresh(opts, cur.current);
        say("");
        return;
      }
      apply(reduce(s, key));
      say("");
    } catch (e) {
      say(e instanceof Error ? e.message : String(e));
    }
  }
  return (
    <Screen
      state={s}
      theme={theme}
      mode={modeOf(opts)}
      writable={writable(opts)}
      label={[opts.mode, opts.target].filter(Boolean).join(" ")}
      message={message}
      helpPage={helpPage}
      onKey={() => {}}
      onRaw={onKey}
    />
  );
}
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
    createRoot(renderer).render(<App start={opts} quit={() => renderer.destroy()} />);
  });
}
