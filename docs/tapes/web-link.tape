# Hermetic: fixture repo and plugin copies under /tmp/git-gud-demo, --clean nvim, browser stubbed.
Output docs/media/web-link.gif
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
Type ":lua vim.fn.system({'git','remote','set-url','origin','https://git.example.com/acme/widgets.git'})"
Enter
Type " gD"
Sleep 3s
Type "t"
Type "HEAD~2...HEAD"
Enter
Sleep 3s
Ctrl+\
Ctrl+n
Type ":LazydiffClose"
Enter
Sleep 1s
Type ":GitGudWeb"
Enter
Sleep 1500ms
Screenshot docs/media/web-link.png
Type " gL"
Sleep 1500ms
Screenshot docs/media/yank-link.png
