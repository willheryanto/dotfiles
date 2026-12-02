return {
  "folke/which-key.nvim",
  event = "VeryLazy",
  opts = {
    preset = "helix",
    spec = {
      {
        mode = { "n", "v" },
        { "<leader><tab>", group = "tabs" },
        { "<leader>b", group = "buffer" },
        { "<leader>c", group = "code" },
        { "<leader>d", group = "debug" },
        { "<leader>f", group = "file/find" },
        { "<leader>g", group = "git" },
        { "<leader>r", group = "rest/http" },
        { "<leader>gb", group = "blame" },
        { "<leader>gc", group = "commits" },
        { "<leader>gd", group = "diff" },
        { "<leader>gh", group = "hunks" },
        { "<leader>l", group = "leetcode" },
        { "<leader>m", group = "markdown" },
        { "<leader>o", group = "obsidian" },
        { "<leader>q", group = "quit/session" },
        { "<leader>s", group = "search" },
        { "<leader>t", group = "terminal" },
        { "<leader>T", group = "test" },
        { "<leader>u", group = "ui" },
        { "<leader>w", group = "windows", proxy = "<c-w>" },
        { "<leader>x", group = "diagnostics/quickfix" },
        { "<localleader>v", group = "review" },
        { "[", group = "prev" },
        { "]", group = "next" },
        { "g", group = "goto" },
        { "z", group = "fold" },
      },
    },
  },
  keys = {
    {
      "<leader>?",
      function()
        require("which-key").show({ global = false })
      end,
      desc = "Buffer Keymaps",
    },
  },
}
