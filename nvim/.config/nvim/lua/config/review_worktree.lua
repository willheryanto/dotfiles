-- Open review files from a per-PR git worktree at the PR head, so they are real files with LSP
local M = {}

local root = vim.fn.stdpath("cache") .. "/review"

local function git(args, cwd)
  return vim.system(vim.list_extend({ "git" }, args), { text = true, cwd = cwd }):wait()
end

local function remove_worktree(main_repo, dir)
  git({ "worktree", "remove", "--force", dir }, main_repo)
  git({ "worktree", "prune" }, main_repo)
end

-- A PR still under review in this Neovim: an Octo review tab on it, or a Claude chat or review buffer of
-- octo-claude (`claude` runs in the worktree)
local function in_use(repo, number)
  for tab, review in pairs(require("octo.reviews").reviews) do
    local pr = review.pull_request
    -- octo can keep the review of a closed tab
    if pr.repo == repo and pr.number == number and vim.api.nvim_tabpage_is_valid(tonumber(tab)) then return true end
  end
  local key = ("%s#%d@"):format(repo, number)
  return vim.iter(vim.api.nvim_list_bufs()):any(function(buf)
    return vim.startswith(vim.b[buf].octo_claude_pr or "", key)
  end)
end

-- Remove worktrees of merged/closed PRs without blocking; `keep` is the one being opened
local function clean_finished(repo, git_root, keep)
  for _, dir in ipairs(vim.fn.glob(("%s/%s/pr-*"):format(root, repo), false, true)) do
    local n = dir:match("pr%-(%d+)$")
    if n and dir ~= keep then
      -- scheduled: `in_use` reads buffers and tabs, and is asked only now, as a review may have started meanwhile
      vim.system({ "gh", "pr", "view", n, "--repo", repo, "--json", "state" }, { text = true }, vim.schedule_wrap(function(res)
        local ok, pr = pcall(vim.json.decode, res.stdout)
        if res.code == 0 and ok and (pr.state == "MERGED" or pr.state == "CLOSED") and not in_use(repo, tonumber(n)) then
          vim.system({ "git", "worktree", "remove", "--force", dir }, { cwd = git_root }, function()
            vim.system({ "git", "worktree", "prune" }, { cwd = git_root })
          end)
        end
      end))
    end
  end
end

-- Create or update the PR's worktree at `sha`; returns its directory and the main repo root, throws why not
---@param o { repo: string, pr: integer, sha: string }
---@return string, string
function M.ensure(o)
  -- the PR repo's ghq clone, not Neovim's cwd: a PR can be opened from any directory
  local git_root = vim.fn.expand("~/ghq/github.com/") .. o.repo
  if not vim.uv.fs_stat(git_root) then error(("no clone of %s at %s"):format(o.repo, git_root), 0) end
  local function has_sha()
    return git({ "cat-file", "-e", o.sha .. "^{commit}" }, git_root).code == 0
  end
  if not has_sha() then
    local res = git({ "fetch", "origin", ("pull/%d/head"):format(o.pr) }, git_root)
    if res.code ~= 0 then error(vim.trim(res.stderr), 0) end
    if not has_sha() then error(("%s is not in pull/%d/head"):format(o.sha:sub(1, 8), o.pr), 0) end
  end

  local dir = ("%s/%s/pr-%d"):format(root, o.repo, o.pr)
  if not vim.uv.fs_stat(dir) then
    vim.fn.mkdir(vim.fn.fnamemodify(dir, ":h"), "p")
    local res = git({ "worktree", "add", "--detach", dir, o.sha }, git_root)
    if res.code ~= 0 then error(vim.trim(res.stderr), 0) end
    local modules = git_root .. "/node_modules"
    if vim.uv.fs_stat(modules) and not vim.uv.fs_lstat(dir .. "/node_modules") then
      vim.uv.fs_symlink(modules, dir .. "/node_modules")
    end
  elseif vim.trim(git({ "rev-parse", "HEAD" }, dir).stdout) ~= o.sha then
    -- --force: edits made in the review chat must not keep the worktree on the old head
    git({ "checkout", "--force", "--detach", o.sha }, dir)
  end

  return dir, git_root
end

---@param o { repo: string, pr: integer, sha: string, path: string, line: integer }
---@return boolean
function M.open(o)
  local ok, dir, git_root = pcall(M.ensure, o)
  if not ok then
    vim.notify(dir, vim.log.levels.ERROR)
    return false
  end
  clean_finished(o.repo, git_root, dir)

  local file = dir .. "/" .. o.path
  if not vim.uv.fs_stat(file) then
    vim.notify(("%s does not exist at %s"):format(o.path, o.sha:sub(1, 8)), vim.log.levels.WARN)
    return false
  end
  local buf = vim.fn.bufnr(file)
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
    -- the worktree may have moved to another sha since it was loaded
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_call(buf, function() vim.cmd("silent! edit!") end)
  end
  vim.cmd("edit " .. vim.fn.fnameescape(file))
  vim.api.nvim_win_set_cursor(0, { math.min(o.line, vim.api.nvim_buf_line_count(0)), 0 })
  return true
end

-- the latest `M.definition` call: an earlier one still waiting for its server must not move the cursor
local definition_call = 0

-- Go to definition from the RIGHT side of a review diff. The LSP on the diff buffer has no project, so ask the
-- one of the same file in the PR-head worktree, whose text is the same
---@param o { repo: string, pr: integer, sha: string, path: string }
function M.definition(o)
  local ok, dir = pcall(M.ensure, o)
  if not ok then
    vim.notify(dir, vim.log.levels.ERROR)
    return
  end
  local file = dir .. "/" .. o.path
  if not vim.uv.fs_stat(file) then
    vim.notify(("%s does not exist at %s"):format(o.path, o.sha:sub(1, 8)), vim.log.levels.WARN)
    return
  end

  definition_call = definition_call + 1
  local call = definition_call
  local method = "textDocument/definition"
  local origin = vim.api.nvim_get_current_buf()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local buf = vim.fn.bufadd(file)
  vim.fn.bufload(buf)

  -- `tries`: how often to ask again. A server that just started answers before its project is loaded, with nothing
  -- or with the import under the cursor as its own definition
  local function request(client, tries)
    local enc = client.offset_encoding
    local cur = { line = row - 1, character = vim.str_utfindex(line, enc, col, false) }
    client:request(method, { textDocument = { uri = vim.uri_from_bufnr(buf) }, position = cur }, function(err, result)
      -- the server can take a while to start; don't jump once the diff was left or gd was pressed again
      if vim.api.nvim_get_current_buf() ~= origin or call ~= definition_call then return end
      local locs = vim.islist(result) and result or { result }
      local loc = locs[1]
      local range = loc and (loc.targetSelectionRange or loc.range)
      local here = #locs == 1 and vim.uri_to_bufnr(loc.targetUri or loc.uri) == buf
      local own = here
        and range.start.line == cur.line
        and range.start.character <= cur.character
        and cur.character <= range["end"].character
      if (not loc or own) and tries > 0 then
        vim.defer_fn(function()
          -- closing a tab stops the worktree's server and deletes its buffers
          if vim.api.nvim_buf_is_valid(buf) and not client:is_stopped() then request(client, tries - 1) end
        end, 500)
      elseif not loc then
        vim.notify(err and err.message or "No definition found", vim.log.levels.INFO)
      elseif #locs > 1 then
        vim.fn.setqflist({}, " ", { title = "Definitions", items = vim.lsp.util.locations_to_items(locs, enc) })
        require("fzf-lua").quickfix()
      elseif not here then
        vim.lsp.util.show_document(loc, enc)
      elseif not own then
        -- defined elsewhere in this file: stay in the diff
        local text = vim.api.nvim_buf_get_lines(origin, range.start.line, range.start.line + 1, false)[1] or ""
        vim.cmd("normal! m'")
        vim.api.nvim_win_set_cursor(0, { range.start.line + 1, vim.str_byteindex(text, enc, range.start.character, false) })
      end
    end, buf)
  end

  local client = vim.lsp.get_clients({ bufnr = buf, method = method })[1]
  -- an attached server may still be loading: it reports that as progress
  if client then return request(client, next(client.progress.pending) and 20 or 0) end
  local attached = false
  local wait = vim.api.nvim_create_autocmd("LspAttach", {
    buffer = buf,
    callback = function(ev)
      local c = vim.lsp.get_client_by_id(ev.data.client_id)
      if c and c:supports_method(method) then
        attached = true
        request(c, 20)
        return true
      end
    end,
  })
  vim.defer_fn(function()
    if attached then return end
    pcall(vim.api.nvim_del_autocmd, wait)
    vim.notify("No LSP with go to definition for " .. o.path, vim.log.levels.WARN)
  end, 10000)
end

vim.api.nvim_create_autocmd({ "BufReadPost", "BufEnter" }, {
  pattern = root .. "/*",
  callback = function(args)
    vim.bo[args.buf].readonly = true
    vim.bo[args.buf].modifiable = false
  end,
})

-- Stop review LSP clients once none of their buffers is on screen anymore
vim.api.nvim_create_autocmd("TabClosed", {
  callback = function()
    for _, client in ipairs(vim.lsp.get_clients()) do
      if client.root_dir and vim.startswith(client.root_dir, root .. "/") then
        local bufs = vim.tbl_keys(client.attached_buffers)
        local shown = vim.iter(bufs):any(function(b) return vim.fn.bufwinid(b) ~= -1 end)
        if not shown then
          client:stop()
          for _, b in ipairs(bufs) do
            if vim.api.nvim_buf_is_valid(b) then vim.api.nvim_buf_delete(b, { force = true }) end
          end
        end
      end
    end
  end,
})

vim.api.nvim_create_user_command("ReviewClean", function(cmd)
  if cmd.bang then
    for _, dir in ipairs(vim.fn.glob(root .. "/*/*/pr-*", false, true)) do
      local common = git({ "rev-parse", "--path-format=absolute", "--git-common-dir" }, dir).stdout
      remove_worktree(vim.fn.fnamemodify(vim.trim(common), ":h"), dir)
    end
    return
  end
  local git_root = vim.trim(git({ "rev-parse", "--show-toplevel" }).stdout)
  for line in git({ "worktree", "list", "--porcelain" }, git_root).stdout:gmatch("[^\n]+") do
    local dir = line:match("^worktree (.+)$")
    if dir and vim.startswith(dir, root .. "/") then remove_worktree(git_root, dir) end
  end
end, { bang = true, desc = "Remove review worktrees (! for every repo)" })

return M
