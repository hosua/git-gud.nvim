# Hermetic: the standalone diff app on a throwaway repo under /tmp/git-gud-diff-demo, no user config.
# Needs an opentui.nvim checkout with bin/opentui-nvim built: OPENTUI_DIR=<path> vhs docs/tapes/diff-viewer.tape
Output docs/media/diff-viewer.gif
Set Shell bash
Set FontSize 14
Set Width 1300
Set Height 700
Set Padding 8
Set TypingSpeed 40ms
Hide
Type "export PS1='$ '; bash docs/tapes/diff-demo.sh $PWD $OPENTUI_DIR && cd /tmp/git-gud-diff-demo/repo && clear" Enter
Sleep 2s
Type "../gd --mode=diff" Enter
Sleep 2s
Show
Screenshot docs/media/diff-viewer.png
Sleep 500ms
Type "s"
Wait+Screen@10s /Staged/
Sleep 1s
Screenshot docs/media/diff-viewer-staged-hunk.png
Type "}"
Sleep 400ms
Type "jjjj"
Sleep 400ms
Type "V"
Wait+Screen@10s /SELECT/
Sleep 1s
Screenshot docs/media/diff-viewer-lines.png
Type "?"
Wait+Screen@10s /Keys \(/
Sleep 1s
Screenshot docs/media/diff-viewer-keys.png
Type "?"
Sleep 1s
Type "x"
Wait+Screen@10s /Default: No/
Sleep 1s
Screenshot docs/media/diff-viewer-discard.png
Type "n"
Sleep 1s
Type "q"
Sleep 500ms
