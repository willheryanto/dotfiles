-- octo-claude: Claude Code explanations and review findings inside Octo PR reviews
return {
  dir = vim.fn.expand("~/ghq/github.com/willheryanto/octo-claude.nvim"),
  lazy = true,
  -- :OctoClaude loads it before the first review keymap does
  cmd = "OctoClaude",
  opts = {
    -- run Claude in the PR-head worktree, so it reads the code under review
    cwd = function(pr)
      return require("config.review_worktree").ensure({ repo = pr.repo, pr = pr.number, sha = pr.right.commit })
    end,
  },
}
