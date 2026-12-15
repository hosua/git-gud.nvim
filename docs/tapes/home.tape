# Hermetic: nvim --clean with docs/tapes/home-init.lua on a throwaway repo under /tmp/git-gud-home-demo.
# Needs OPENTUI_DIR (opentui.nvim checkout with bin/opentui-nvim), SMOKE_PLENARY_DIR and SMOKE_POPUP_DIR.
Output docs/media/home.gif
Set Shell bash
Set FontSize 13
Set Width 1400
Set Height 760
Set Padding 8
Set TypingSpeed 40ms
Hide
Type "export PS1='$ '; export GIT_CONFIG_GLOBAL=/dev/null; R=$PWD; bash docs/tapes/home-demo.sh && cd /tmp/git-gud-home-demo/repo && clear" Enter
Sleep 2s
Type "nvim --clean -u $R/docs/tapes/home-init.lua notes.txt" Enter
Sleep 2s
Type ":GitGud home" Enter
Wait+Screen@10s /Git Home/
Sleep 1s
Show
Screenshot docs/media/home-status.png
Sleep 2s
Sleep 1s
Type "jj"
Sleep 800ms
Type "D"
Wait+Screen@10s /y proceed/
Sleep 1s
Screenshot docs/media/home-discard-confirm.png
Sleep 2s
Type "n"
Sleep 800ms
Type "2"
Wait+Screen@10s /Author:/
Sleep 1s
Screenshot docs/media/home-log.png
Sleep 2s
Type "3"
Wait+Screen@10s /feature\/login/
Sleep 1500ms
Screenshot docs/media/home-branches.png
Sleep 2s
Type "4"
Wait+Screen@10s /epsilon/
Sleep 1s
Screenshot docs/media/home-stash.png
Sleep 2s
Type "1"
Sleep 500ms
Type ":"
Wait+Screen@10s /Git command palette/
Sleep 1s
Screenshot docs/media/home-palette.png
Sleep 2s
Escape
Sleep 500ms
Type "c"
Wait+Screen@10s /Amend HEAD/
Sleep 1s
Screenshot docs/media/home-commit-form.png
Sleep 2s
Escape
Sleep 500ms
Type "q"
Sleep 500ms
