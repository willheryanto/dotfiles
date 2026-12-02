-- HTTP client plugins
return {
  -- Treesitter for HTTP files
  {
    "nvim-treesitter/nvim-treesitter",
    opts = {
      ensure_installed = { "http", "graphql" },
    },
  },

  -- Kulala: HTTP client for .http files
  {
    -- local clone of dkarter/kulala.nvim: v5.3.4, the last release before kulala-core,
    -- which is closed-source and needs a license token
    dir = vim.fn.expand("~/ghq/github.com/willheryanto/kulala.nvim"),
    -- lazy doesn't build local plugins on its own; run `:Lazy build kulala.nvim` after pulling
    build = "scripts/build.lua",
    ft = "http",
    keys = {
      { "<leader>rr", function() require("kulala").run() end, desc = "Run request" },
      { "<leader>ra", function() require("kulala").run_all() end, desc = "Run all requests" },
      { "<leader>rp", function() require("kulala").jump_prev() end, desc = "Previous request" },
      { "<leader>rn", function() require("kulala").jump_next() end, desc = "Next request" },
      { "<leader>ri", function() require("kulala").inspect() end, desc = "Inspect response" },
      { "<leader>ry", function() require("kulala").copy() end, desc = "Copy as cURL" },
      { "<leader>rt", function() require("kulala").toggle_view() end, desc = "Toggle body/headers" },
    },
    opts = {
      split_direction = "vertical",
      default_view = "body",
      ui = {
        -- default 32KB hides most real API responses behind a "Path to response" stub
        max_response_size = 1024 * 1024,
      },
      kulala_keymaps = {
        -- default "V" shadows visual-line mode in the response buffer
        ["Show verbose"] = { "<leader>rv", function() require("kulala.ui").show_verbose() end },
      },
    },
    config = function(_, opts)
      require("kulala").setup(opts)

      -- the pinned commit silently sends these newer variables as empty strings
      local dynamic_vars = require("kulala.parser.dynamic_vars")
      local read = dynamic_vars.read
      dynamic_vars.read = function(name)
        local env_name = name:match("^%$env%.(.+)$") or name:match("^%$processEnv%s+(.+)$")
        if env_name then return require("kulala.parser.env").get_env()[env_name] or read(name) end
        if name == "$guid" then return read("$uuid") end
        if name == "$datetime iso8601" then return read("$isoTimestamp") end
        local min, max = name:match("^%$randomInt%s+(%d+)%s+(%d+)$")
        if min then return math.random(tonumber(min), tonumber(max)) end
        return read(name)
      end
    end,
  },

  -- Curl: Adhoc curl requests
  {
    "oysandvik94/curl.nvim",
    cmd = { "CurlOpen", "CurlClose" },
    dependencies = { "nvim-lua/plenary.nvim" },
    keys = {
      { "<leader>rc", "<cmd>CurlOpen<cr>", desc = "Open Curl scratchpad" },
      { "<leader>rC", "<cmd>CurlClose<cr>", desc = "Close Curl" },
    },
    opts = {},
  },
}
