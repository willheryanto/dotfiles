if status is-interactive
    export EDITOR=nvim
    alias vim=$EDITOR
    alias lg=lazygit
    export MANPAGER='nvim +Man!'

    export MCFLY_FUZZY=2
    export MCFLY_RESULTS_SORT=LAST_RUN
    mcfly init fish | source

    set -gx _ZO_EXCLUDE_DIRS "$HOME:$HOME/ghq/github.com/willheryanto/ynab:$HOME/ghq/github.com/willheryanto/ynab/*"
    zoxide init fish | source

    direnv hook fish | source
end
