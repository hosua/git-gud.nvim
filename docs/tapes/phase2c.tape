# Hermetic: nvim --clean with docs/tapes/phase2c-init.lua on a throwaway repo under /tmp/git-gud-2c-demo.
# Needs OPENTUI_DIR (opentui.nvim checkout with bin/opentui-nvim), SMOKE_PLENARY_DIR and SMOKE_POPUP_DIR.
Output docs/media/phase2c.gif
Set Shell bash
Set FontSize 13
Set Width 1400
Set Height 760
Set Padding 8
Set TypingSpeed 40ms
Hide
Type "export PS1='$ '; export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=demo GIT_COMMITTER_EMAIL=demo@example.com; R=$PWD; bash docs/tapes/phase2c-demo.sh && cd /tmp/git-gud-2c-demo/repo && clear" Enter
Sleep 3s
Type "nvim --clean -u $R/docs/tapes/phase2c-init.lua a.txt" Enter
Sleep 2s
Type ":GitGud home" Enter
Wait+Screen@10s /Git Home/
Sleep 1s
Show
Type "2"
Wait+Screen@10s /Edit b, add e/
Sleep 1s
Type "jjj"
Sleep 500ms
Type@800ms "b"
Wait+Screen@10s /Bisect/
Sleep 1s
Screenshot docs/media/phase2c-bisect-menu.png
Sleep 1s
Type "q"
Sleep 800ms
Enter
Wait+Screen@10s /Files ·/
Sleep 1s
Screenshot docs/media/phase2c-commit-files.png
Sleep 500ms
Type " "
Sleep 800ms
Screenshot docs/media/phase2c-commit-files.png
Enter
Wait+Screen@10s /Pick changes/
Sleep 1s
Screenshot docs/media/phase2c-builder.png
Sleep 500ms
Type "j"
Sleep 300ms
Type "j"
Sleep 300ms
Type " "
Sleep 800ms
Ctrl+P
Wait+Screen@10s /Patch ·/
Sleep 1s
Screenshot docs/media/phase2c-patch-menu.png
Sleep 1s
Type "q"
Sleep 600ms
Type "q"
Sleep 600ms
Type "q"
Sleep 800ms
Type "6"
Wait+Screen@10s /Worktrees/
Sleep 1s
Screenshot docs/media/phase2c-repo.png
Sleep 1s
Type ":"
Wait+Screen@10s /Git command palette/
Sleep 600ms
Type "/"
Sleep 600ms
Type "Changed files since"
Sleep 800ms
Screenshot docs/media/phase2c-palette-custom.png
Enter
Sleep 800ms
Enter
Wait+Screen@10s /Since which ref/
Sleep 1s
Screenshot docs/media/phase2c-custom-prompt.png
Sleep 1s
Enter
Sleep 1500ms
Screenshot docs/media/phase2c-custom-output.png
Sleep 1s
Enter
Sleep 600ms
Type "1"
Sleep 800ms
Type "/"
Type "a.t"
Sleep 800ms
Screenshot docs/media/phase2c-filter.png
Sleep 1s
