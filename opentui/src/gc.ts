// A collection when the screen has been quiet for a moment. JavaScriptCore collects late, so every
// reload of a big diff and every burst of keys leaves garbage that counts in the window's RSS until
// the next collection; a quiet moment costs a few milliseconds and nobody is typing.
const gc = (globalThis as { Bun?: { gc(sync: boolean): void } }).Bun?.gc;
let timer: ReturnType<typeof setTimeout> | undefined;
export function collectWhenIdle(after = 250) {
  if (!gc) return;
  if (timer) clearTimeout(timer);
  timer = setTimeout(() => {
    timer = undefined;
    gc(true);
  }, after);
  timer.unref?.();
}
