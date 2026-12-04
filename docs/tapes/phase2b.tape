# Hermetic: nvim --clean with docs/tapes/home-init.lua on a throwaway repo under /tmp/git-gud-2b-demo.
# Needs OPENTUI_DIR (opentui.nvim checkout with bin/opentui-nvim), SMOKE_PLENARY_DIR and SMOKE_POPUP_DIR.
Output docs/media/phase2b.gif
Set Shell bash
Set FontSize 13
Set Width 1400
Set Height 760
Set Padding 8
Set TypingSpeed 40ms
Hide
Type "export PS1='$ '; export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=demo GIT_COMMITTER_EMAIL=demo@example.com; R=$PWD; bash docs/tapes/phase2b-demo.sh && cd /tmp/git-gud-2b-demo/repo && clear" Enter
Sleep 2s
Type "nvim --clean -u $R/docs/tapes/home-init.lua a.txt" Enter
Sleep 2s
Type ":GitGud home" Enter
Wait+Screen@10s /Git Home/
Sleep 1s
Show
Type "2"
Wait+Screen@10s /Add line four/
Sleep 1s
Screenshot docs/media/phase2b-log.png
Sleep 1s
Screenshot docs/media/phase2b-log.png
Type "jj"
Sleep 500ms
Type "i"
Wait+Screen@10s /Rebase plan/
Sleep 1s
Type "d"
Sleep 800ms
Screenshot docs/media/phase2b-plan.png
Sleep 1s
Screenshot docs/media/phase2b-plan.png
Type "q"
Sleep 800ms
Type "5"
Wait+Screen@10s /HEAD reflog/
Sleep 1s
Screenshot docs/media/phase2b-reflog.png
Sleep 1s
Screenshot docs/media/phase2b-reflog.png
Type "6"
Wait+Screen@10s /Remotes/
Sleep 1s
Screenshot docs/media/phase2b-repo.png
Sleep 1s
Screenshot docs/media/phase2b-repo.png
Type "2"
Sleep 500ms
Type "u"
Wait+Screen@10s /undo last history move/
Sleep 2s
Screenshot docs/media/phase2b-undo-confirm.png
Sleep 1s
Screenshot docs/media/phase2b-undo-confirm.png
Type "n"
Sleep 500ms
Type "q"
Sleep 500ms
Type ":qa!" Enter
Sleep 1500ms
Hide
Type "git merge clash >/dev/null 2>&1; clear" Enter
Sleep 1s
Type "nvim --clean -u $R/docs/tapes/home-init.lua a.txt" Enter
Sleep 2s
Type ":GitGud home" Enter
Wait+Screen@10s /merge in progress/
Show
Sleep 1s
Screenshot docs/media/phase2b-conflicts.png
Sleep 1s
Screenshot docs/media/phase2b-conflicts.png
Type "M"
Wait+Screen@10s /Resolve/
Sleep 1s
Screenshot docs/media/phase2b-conflict-screen.png
Sleep 1s
Screenshot docs/media/phase2b-conflict-screen.png
Type "q"
Sleep 500ms
Type "O"
Wait+Screen@10s /abort the merge/
Sleep 1s
Screenshot docs/media/phase2b-operation-menu.png
Sleep 1s
Screenshot docs/media/phase2b-operation-menu.png
Escape
Sleep 500ms
Type "q"
Sleep 500ms
