-- Review todo shared with the `octo` script: mark PRs done and move between its review tabs in Rex
local M = {}

-- same rule as the script
function M.path()
  local todo = vim.env.OCTO_TODO
  if todo and todo ~= "" then return todo end
  local state = vim.env.XDG_STATE_HOME
  if not state or state == "" then state = vim.env.HOME .. "/.local/state" end
  return state .. "/octo/review.md"
end

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local lines = {}
  for line in f:lines() do
    lines[#lines + 1] = line
  end
  f:close()
  return lines
end

---@return string?, string?
local function parse_item(line)
  return line:match("^ *%- %[([ x%-])%] (%S+)")
end

-- Mark url's first open item done; returns "flipped", the state of its first item when none is open, or nil when the
-- url isn't in the file, plus that item's section key and the section's done and total counts
---@return string?, string?, integer?, integer?
function M._flip(path, url)
  local lines = read(path)
  if not lines then return nil end
  local hit, first
  for i, line in ipairs(lines) do
    local state, u = parse_item(line)
    if u == url then
      first = first or i
      if state == " " then
        hit = i
        break
      end
    end
  end
  if not first then return nil end
  local result = parse_item(lines[first])
  if hit then
    lines[hit] = (lines[hit]:gsub("%[ %]", "[x]", 1))
    result = "flipped"
    local tmp = ("%s.%d.%d.tmp"):format(path, vim.fn.getpid(), vim.uv.hrtime())
    vim.fn.writefile(lines, tmp)
    assert(os.rename(tmp, path))
  end

  local line_no = hit or first
  local key, done, total = nil, 0, 0
  local start = 1
  for i = line_no, 1, -1 do
    local heading = lines[i]:match("^## (.*)")
    if heading then
      key = heading:match("^%S+") or heading
      start = i + 1
      break
    end
  end
  if key then
    for i = start, #lines do
      if lines[i]:match("^## ") then break end
      local state = parse_item(lines[i])
      if state == "x" then done = done + 1 end
      if state == "x" or state == " " then total = total + 1 end
    end
  end
  return result, key, done, total
end

local function current_pr()
  local review = require("octo.reviews").get_current_review()
  if review and review.pull_request then return review.pull_request.repo, review.pull_request.number end
  local buffer = require("octo.utils").get_current_buffer()
  if buffer and buffer:isPullRequest() then return buffer.repo, buffer.number end
end

-- octo's count_pending_comments, which is local there
local function pending_comments(repo, number)
  local count = 0
  for _, review in pairs(require("octo.reviews").reviews) do
    local pr = review.pull_request
    if pr and pr.repo == repo and tonumber(pr.number) == tonumber(number) and review.id ~= -1 then
      for _, thread in pairs(review.threads or {}) do
        for _, comment in ipairs(thread.comments.nodes) do
          if comment.pullRequestReview.state == "PENDING" and type(comment.body) == "string" and vim.trim(comment.body) ~= "" then
            count = count + 1
          end
        end
      end
    end
  end
  return count
end

local last_press = { url = nil, time = 0 }

function M.done()
  local repo, number = current_pr()
  if not repo then
    vim.notify("Not in an Octo PR or review", vim.log.levels.WARN)
    return
  end
  local url = ("https://github.com/%s/pull/%d"):format(repo, number)

  local pending = pending_comments(repo, number)
  local now = vim.uv.hrtime() / 1e6
  local again = last_press.url == url and now - last_press.time < 5000
  last_press = { url = url, time = now }
  if pending > 0 and not again then
    vim.notify(("%d pending comments not submitted. Press again to mark done anyway."):format(pending), vim.log.levels.WARN)
    return
  end

  local path = M.path()
  local result, key, done, total = M._flip(path, url)
  if not result then
    vim.notify(("not in review todo (%s)"):format(path), vim.log.levels.WARN)
    return
  end
  if result ~= "flipped" then
    vim.notify(("%s#%d is already marked [%s]"):format(repo, number, result))
    return
  end
  vim.notify(("done: %s#%d%s"):format(repo, number, key and (" (%s %d/%d)"):format(key, done, total) or ""))

  -- only the PR this session was opened for: after ]s the current PR is a stack neighbour
  if url == vim.env.OCTO_SESSION_PR then
    -- back to the picker tab once nvim does quit: Rex would show some other tab when this one closes
    vim.api.nvim_create_autocmd("VimLeavePre", {
      once = true,
      callback = function()
        vim.system({ "octo", "__nav", "picker" }):wait()
      end,
    })
    vim.cmd("confirm qa")
  end
end

---@param dir "next"|"prev"
function M.nav(dir)
  if not vim.env.OCTO_SESSION_PR then
    vim.notify("]r/[r work inside an octo session started from the terminal", vim.log.levels.WARN)
    return
  end
  vim.system({ "octo", "__nav", dir })
end

return M
