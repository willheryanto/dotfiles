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
    -- Review tabs use the same keys as codediff; hunks are ]h/[h via the global diff-mode map. The file panel keeps
    -- octo's <localleader>b / <localleader>e: codediff's <leader>b waits on the <leader>b buffer maps
    mappings = {
      review_diff = {
        select_next_entry = { lhs = "<Tab>" },
        select_prev_entry = { lhs = "<S-Tab>" },
        close_review_tab = { lhs = "q" },
        -- replaced by the worktree gf in the BufEnter autocmd below
        goto_file = { lhs = "" },
      },
      file_panel = {
        select_next_entry = { lhs = "<Tab>" },
        select_prev_entry = { lhs = "<S-Tab>" },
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
    -- stacked diff and floating file panel on a narrow terminal
    require("config.octo_compact")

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

    -- review todo keys of the `octo` script, on PR, review diff and file panel buffers
    local function set_todo_keys(bufnr)
      vim.keymap.set("n", "]r", function()
        require("config.octo_todo").nav("next")
      end, {
        buffer = bufnr,
        silent = true,
        desc = "Next PR in review todo",
      })

      vim.keymap.set("n", "[r", function()
        require("config.octo_todo").nav("prev")
      end, {
        buffer = bufnr,
        silent = true,
        desc = "Previous PR in review todo",
      })

      vim.keymap.set("n", "<localleader>vx", function()
        require("config.octo_todo").done()
      end, {
        buffer = bufnr,
        silent = true,
        desc = "Mark PR done in review todo",
      })
    end

    -- ]s / [s inside a review tab, where octo's own stack jump has no PR buffer to go by: the neighbour layer's
    -- review tab if it is open, else its PR buffer in a new tab
    local function review_stack_neighbor(offset)
      local reviews = require("octo.reviews")
      local utils = require("octo.utils")
      local review = reviews.get_current_review()
      local pr = review and review.pull_request
      local buffer = pr and pr.bufnr and _G.octo_buffers[pr.bufnr]
      -- a review started from the current branch has no PR buffer, which is where octo keeps the stack
      if not (buffer and buffer.number == pr.number and buffer:isPullRequest()) then
        utils.info("No PR buffer for this review to read its stack from")
        return
      end
      local entry = buffer:pullRequest().stackEntry
      if type(entry) ~= "table" or utils.is_blank(entry.stack) then
        utils.info("PR is not part of a stack")
        return
      end
      local target = vim.iter(entry.stack.entries.nodes):find(function(e)
        return e.position == entry.position + offset
      end)
      -- already at that end of the stack: do nothing
      if not target then
        return
      end
      if utils.is_blank(target.pullRequest) then
        utils.info("The stacked PR at position " .. target.position .. " is not accessible")
        return
      end
      local number = target.pullRequest.number
      for tab, other in pairs(reviews.reviews) do
        local handle = tonumber(tab)
        -- octo can keep the review of a closed tab
        if other.pull_request.repo == pr.repo and other.pull_request.number == number and vim.api.nvim_tabpage_is_valid(handle) then
          vim.api.nvim_set_current_tabpage(handle)
          return
        end
      end
      vim.cmd("tabedit " .. utils.get_pull_request_uri(number, pr.repo))
    end

    local function set_review_stack_keys(bufnr)
      vim.keymap.set("n", "]s", function()
        review_stack_neighbor(1)
      end, {
        buffer = bufnr,
        silent = true,
        desc = "Review of the next PR up the stack",
      })

      vim.keymap.set("n", "[s", function()
        review_stack_neighbor(-1)
      end, {
        buffer = bufnr,
        silent = true,
        desc = "Review of the next PR down the stack",
      })
    end

    vim.api.nvim_create_autocmd("FileType", {
      pattern = "octo_panel",
      callback = function(args)
        set_todo_keys(args.buf)
      end,
    })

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
          set_review_stack_keys(args.buf)

          -- gd on the RIGHT side asks the LSP of the PR-head worktree; the one on this buffer has no project
          if require("octo.utils").get_split_and_path(args.buf) == "RIGHT" then
            vim.keymap.set("n", "gd", function()
              local _, path = require("octo.utils").get_split_and_path(args.buf)
              local review = require("octo.reviews").get_current_review()
              local pr = review and review.pull_request
              if not pr then
                return
              end
              -- the worktree is at the PR head; a single commit's diff shows other text
              if review:get_level() ~= "PR" then
                vim.notify("gd works on the whole PR's diff, not on a single commit", vim.log.levels.WARN)
                return
              end
              require("config.review_worktree").definition({
                repo = pr.repo,
                pr = pr.number,
                sha = pr.right.commit,
                path = path,
              })
            end, {
              buffer = args.buf,
              silent = true,
              desc = "Go to definition (PR head worktree)",
            })
          end
        elseif vim.api.nvim_buf_get_name(args.buf):match("^octo://.+/review/.+/threads/") then
          -- K on a review comment asks about its thread: the commented lines and the comments
          vim.keymap.set("n", "K", function()
            require("octo-claude").explain()
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Claude: explain review thread",
          })
          vim.keymap.set("n", "gK", function()
            require("octo-claude").explain({ deep = true })
          end, {
            buffer = args.buf,
            silent = true,
            desc = "Claude: deep explain review thread",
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

        set_todo_keys(args.buf)

        local uri = require("octo.uri").parse(vim.api.nvim_buf_get_name(args.buf))
        if uri and uri.kind == "pull" then
          -- a session started by `octo` opens straight into the review of its PR, once per nvim
          local pr_url = "https://github.com/" .. uri.repo .. "/pull/" .. uri.id
          if vim.env.OCTO_SESSION_PR == pr_url and not vim.g.octo_review_started then
            when_octo_pr_ready(args.buf, function()
              -- an earlier BufEnter's wait may have started it meanwhile
              if vim.g.octo_review_started then
                return
              end
              vim.g.octo_review_started = true
              require("octo.reviews").start_or_resume_review()
            end)
          end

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

    -- the Claude pane's chat and review get the same keys: there the shown view's key hides the pane, the
    -- other one switches to its view
    vim.api.nvim_create_autocmd("User", {
      pattern = "OctoClaudeView",
      callback = function(ev)
        vim.keymap.set("n", "<localleader>ka", function()
          require("octo-claude").assess()
        end, {
          buffer = ev.data.buf,
          silent = true,
          desc = "Claude: review PR",
        })

        vim.keymap.set("n", "<localleader>kc", function()
          require("octo-claude").chat()
        end, {
          buffer = ev.data.buf,
          silent = true,
          desc = "Claude: chat about PR",
        })

        set_review_stack_keys(ev.data.buf)
      end,
    })
  end,
}
