-- Octo: GitHub issues and PRs in Neovim
return {
  "pwntester/octo.nvim",
  cmd = "Octo",
  dependencies = {
    "nvim-lua/plenary.nvim",
    "nvim-tree/nvim-web-devicons",
    "ibhagwan/fzf-lua",
  },
  keys = {
    { "<leader>gi", "<cmd>Octo issue list<cr>", desc = "List Issues" },
    { "<leader>gI", "<cmd>Octo issue create<cr>", desc = "Create Issue" },
    { "<leader>gp", "<cmd>Octo pr list<cr>", desc = "List PRs" },
    { "<leader>gP", "<cmd>Octo pr create<cr>", desc = "Create PR" },
    { "<leader>gr", "<cmd>Octo repo list<cr>", desc = "List Repos" },
    { "<leader>gA", "<cmd>Octo actions<cr>", desc = "Octo Actions" },
  },
  opts = {
    picker = "fzf-lua",
    suppress_missing_scope = {
      projects_v2 = true,
    },
    ui = {
      fold_checks = false,
    },
    -- Review tabs use the same keys as codediff; hunks are ]h/[h via the global diff-mode map
    mappings = {
      review_diff = {
        select_next_entry = { lhs = "<Tab>" },
        select_prev_entry = { lhs = "<S-Tab>" },
        toggle_files = { lhs = "<leader>b" },
        focus_files = { lhs = "<leader>e" },
        close_review_tab = { lhs = "q" },
        -- replaced by the worktree gf in the BufEnter autocmd below
        goto_file = { lhs = "" },
      },
      file_panel = {
        select_next_entry = { lhs = "<Tab>" },
        select_prev_entry = { lhs = "<S-Tab>" },
        toggle_files = { lhs = "<leader>b" },
        focus_files = { lhs = "<leader>e" },
        close_review_tab = { lhs = "q" },
      },
      review_thread = {
        select_next_entry = { lhs = "<Tab>" },
        select_prev_entry = { lhs = "<S-Tab>" },
      },
      submit_win = {
        approve_review = { lhs = "<C-p>", desc = "Approve review" },
      },
    },
  },
  config = function(_, opts)
    require("octo").setup(opts)

    local function when_octo_pr_ready(bufnr, callback)
      local attempts = 0

      local function retry()
        if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_get_current_buf() ~= bufnr then
          return
        end

        local buffer = require("octo.utils").get_current_buffer()
        if buffer and buffer:isPullRequest() then
          callback()
          return
        end

        attempts = attempts + 1
        if attempts < 50 then
          vim.defer_fn(retry, 100)
        else
          vim.notify("Octo PR is still loading", vim.log.levels.WARN)
        end
      end

      retry()
    end

    -- Private GitHub attachments only download via a short-lived signed URL,
    -- which the markdown render API returns for the image src.
    local function show_image_under_cursor()
      local line = vim.api.nvim_get_current_line()
      local url = line:match('src="([^"]+)"')
        or line:match("!%[.-%]%((%S-)%)")
        or line:match("https://github%.com/user%-attachments/assets/[%w%-]+")
      if not url then
        vim.notify("No image on this line", vim.log.levels.WARN)
        return
      end
      local buffer = require("octo.utils").get_current_buffer()
      if not buffer then
        vim.notify("Not an Octo issue or PR buffer", vim.log.levels.WARN)
        return
      end

      local function show(file)
        Snacks.image.setup()
        -- wipe on close so reopening re-reads the file and re-attaches the image
        Snacks.win({ file = file, width = 0.9, height = 0.9, border = "rounded", bo = { bufhidden = "wipe" } })
      end

      local dir = vim.fn.stdpath("cache") .. "/octo-images"
      local file = dir .. "/" .. vim.fn.sha256(url):sub(1, 16)
      local cached = vim.fn.glob(file .. ".*", false, true)[1]
      if cached then
        show(cached)
        return
      end
      vim.fn.mkdir(dir, "p")
      vim.notify("Fetching image...")

      local text = ('<img src="%s">'):format(url)
      vim.system({ "gh", "api", "markdown", "-f", "text=" .. text, "-f", "mode=gfm", "-f", "context=" .. buffer.repo }, { text = true }, function(res)
        local signed = res.code == 0 and res.stdout:match('src="([^"]+)"')
        if not signed then
          vim.schedule(function()
            vim.notify("Could not resolve image URL: " .. (res.stderr or ""), vim.log.levels.ERROR)
          end)
          return
        end
        signed = signed:gsub("&amp;", "&")
        vim.system({ "curl", "-sfL", "-o", file, "-w", "%{content_type}", signed }, { text = true }, function(dl)
          local ext = dl.code == 0 and dl.stdout:match("^image/(%w+)")
          vim.schedule(function()
            if not ext then
              vim.fn.delete(file)
              vim.notify("Image download failed", vim.log.levels.ERROR)
              return
            end
            vim.fn.rename(file, file .. "." .. ext)
            show(file .. "." .. ext)
          end)
        end)
      end)
    end

    -- Octo buffers fill in after :edit, so a stale swap file shows up as E325 mid-render
    -- instead of going through SwapExists. GitHub holds the content, so skip swap files.
    vim.api.nvim_create_autocmd("BufNew", {
      pattern = "octo://*",
      callback = function(args)
        vim.bo[args.buf].swapfile = false
      end,
    })

    vim.api.nvim_create_autocmd("BufEnter", {
      pattern = "octo://*",
      callback = function(args)
        vim.keymap.set("n", "<leader>cO", function()
          local uri = vim.api.nvim_buf_get_name(args.buf)
          local relpath = uri:match("/file/[^/]+/(.+)$")
          local value = relpath or uri
          vim.fn.setreg("+", value)
        end, {
          buffer = args.buf,
          silent = true,
          desc = "Copy Octo file path",
        })

        vim.keymap.set("n", "<localleader>I", show_image_under_cursor, {
          buffer = args.buf,
          silent = true,
          desc = "View image on line",
        })

        -- gf on the RIGHT side of a review diff opens the file from the PR-head worktree
        vim.keymap.set("n", "gf", function()
          local split, path = require("octo.utils").get_split_and_path(args.buf)
          local review = require("octo.reviews").get_current_review()
          local pr = review and review.pull_request
          if split == "RIGHT" and pr and require("config.review_worktree").open({
            repo = pr.repo,
            pr = pr.number,
            sha = pr.right.commit,
            path = path,
            line = vim.api.nvim_win_get_cursor(0)[1],
          }) then
            return
          end
          require("octo.navigation").go_to_file()
        end, {
          buffer = args.buf,
          silent = true,
          desc = "Go to file (PR head worktree)",
        })

        vim.keymap.set("n", "<C-S-y>", "<cmd>Octo comment url<cr>", {
          buffer = args.buf,
          silent = true,
          desc = "Copy comment URL",
        })

        -- K explains the hunk or selection; only in review diffs, which have no LSP hover
        if require("octo.utils").in_diff_window(args.buf) then
          -- also loads the plugin, so the marks of earlier answers show before the first K
          require("octo-claude").mark(args.buf)
          vim.keymap.set({ "n", "x" }, "K", function()
            require("octo-claude").explain()
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Claude: explain hunk or selection",
          })
          vim.keymap.set({ "n", "x" }, "gK", function()
            require("octo-claude").explain({ deep = true })
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Claude: deep explain hunk or selection",
          })
          vim.keymap.set("n", "]k", function()
            require("octo-claude").jump(1)
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Claude: next explained lines",
          })
          vim.keymap.set("n", "[k", function()
            require("octo-claude").jump(-1)
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Claude: previous explained lines",
          })
        end

        vim.keymap.set("n", "<localleader>ka", function()
          require("octo-claude").assess()
        end, {
          buffer = args.buf,
          silent = true,
          desc = "Claude: review PR",
        })

        vim.keymap.set("n", "<localleader>kc", function()
          require("octo-claude").chat()
        end, {
          buffer = args.buf,
          silent = true,
          desc = "Claude: chat about PR",
        })

        vim.keymap.set("n", "<localleader>kl", function()
          require("octo-claude").list()
        end, {
          buffer = args.buf,
          silent = true,
          desc = "Claude: list explanations",
        })

        vim.keymap.set("n", "<localleader>kx", function()
          require("octo-claude").cancel()
        end, {
          buffer = args.buf,
          silent = true,
          desc = "Claude: cancel running and queued",
        })

        local uri = require("octo.uri").parse(vim.api.nvim_buf_get_name(args.buf))
        if uri and uri.kind == "pull" then
          vim.keymap.set("n", "<localleader>vs", function()
            when_octo_pr_ready(args.buf, function()
              require("octo.reviews").start_review()
            end)
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Start PR review",
          })

          local ok, which_key = pcall(require, "which-key")
          if ok and not vim.b[args.buf].octo_which_key_registered then
            which_key.add({
              { "<localleader>vs", desc = "Start PR review", buffer = args.buf },
            })
            vim.b[args.buf].octo_which_key_registered = true
          end

          vim.keymap.set("n", "]s", function()
            when_octo_pr_ready(args.buf, function()
              require("octo.navigation").go_to_stack_neighbor(1)
            end)
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Open next PR up the stack",
          })

          vim.keymap.set("n", "[s", function()
            when_octo_pr_ready(args.buf, function()
              require("octo.navigation").go_to_stack_neighbor(-1)
            end)
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Open next PR down the stack",
          })

          vim.keymap.set("n", "<localleader>pC", "<cmd>Octo pr checks<cr>", {
            buffer = args.buf,
            silent = true,
            desc = "PR checks",
          })
        end
      end,
    })
  end,
}
