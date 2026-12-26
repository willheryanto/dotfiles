# dotfiles

macOS dotfiles, one GNU Stow package per tool. Stowed with `--no-folding`, so other repos can link files into the same folders:

```sh
stow -d ~/ghq/github.com/willheryanto/dotfiles -t ~ --no-folding --ignore='\.DS_Store' --ignore='__pycache__' bin fish nvim ghostty rex
```

After adding a file, run it again with `-R` to link it.

After cloning, turn on the guard that keeps absolute `/Users/<name>` paths out of commits: `git config core.hooksPath .githooks`.
