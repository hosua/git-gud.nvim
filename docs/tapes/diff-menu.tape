# Hermetic: fixture repo and plugin copies under /tmp/git-gud-demo, --clean nvim, browser stubbed.
Output docs/media/diff-menu.gif
Set Shell bash
Set FontSize 14
Set Width 1400
Set Height 800
Set Padding 8
Set TypingSpeed 40ms
Hide
Type "export PS1='$ '; bash docs/tapes/demo.sh $PWD $PWD/.. && cd /tmp/git-gud-demo/proj && export PATH=/tmp/git-gud-demo/bin XDG_DATA_HOME=/tmp/git-gud-demo/data XDG_STATE_HOME=/tmp/git-gud-demo/state XDG_CACHE_HOME=/tmp/git-gud-demo/cache XDG_CONFIG_HOME=/tmp/git-gud-demo/config && clear" Enter
Sleep 5s
Type "nvim --clean -u /tmp/git-gud-demo/init.lua a.txt" Enter
Sleep 2s
Show
Type " gD"
Sleep 3s
Screenshot docs/media/diff-menu.png
Sleep 500ms
Type "jjjjjjj"
Sleep 500ms
Space
Sleep 700ms
Type "j"
Sleep 300ms
Space
Sleep 1s
Screenshot docs/media/diff-menu-marks.png
Enter
Sleep 1s
Screenshot docs/media/diff-menu-range.png
Type "y"
Sleep 3s
Screenshot docs/media/diff-menu-range-lazydiff.png
Sleep 500ms
