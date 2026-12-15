-- Show the Mermaid diagram under the cursor as text in a float, so it works in any terminal. Rendered by
-- mermaid-ascii: flowcharts and sequence diagrams only; a flowchart too wide for the window is redrawn top-down, then
-- with its node labels wrapped. Off until <leader>mm turns it on; <C-w>w (<leader>ww) jumps into the float to scroll
-- a diagram bigger than it (H/L sideways by half its width), q or <Esc> goes back, <leader>mm there turns it off.
if vim.fn.executable("mermaid-ascii") == 0 then return end

local enabled = false
local float = {} -- { win =, buf =, content =, origin = } of the open float
local cache = {} -- rendered lines per max width and diagram source
local pending = {} -- cache keys being rendered

-- A forced :b! or :e! in the float can still load another buffer into it; that window is the user's then
local function float_open()
  return float.win ~= nil and vim.api.nvim_win_is_valid(float.win) and vim.api.nvim_win_get_buf(float.win) == float.buf
end

local function close()
  if float_open() then vim.api.nvim_win_close(float.win, true) end
  float = {}
end

local function child(node, type)
  for c in node:iter_children() do
    if c:type() == type then return c end
  end
end

-- Source of the mermaid fenced block at the cursor (fences included), or nil
local function block_at_cursor(buf)
  local parser = vim.treesitter.get_parser(buf, "markdown", { error = false })
  if not parser then return end
  -- Reparse so the tree includes edits since the last parse (root tree only, no injections)
  local root = parser:parse()[1]:root()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  -- Try the cursor column, then the line's last non-blank one, so a fence in a list (indented, or on the
  -- `- ```mermaid` line itself) is found from column 0
  local last = (vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]:find("%S%s*$") or 1) - 1
  local node
  for _, c in ipairs({ col, last }) do
    node = root:named_descendant_for_range(row, c, row, c)
    while node and node:type() ~= "fenced_code_block" do
      node = node:parent()
    end
    if node then break end
  end
  if not node then return end
  local sr, _, er, ec = node:range()
  if row < sr or row > (ec == 0 and er - 1 or er) then return end
  local info, content = child(node, "info_string"), child(node, "code_fence_content")
  local lang = info and child(info, "language")
  if lang and content and vim.treesitter.get_node_text(lang, buf) == "mermaid" then
    return vim.treesitter.get_node_text(content, buf)
  end
end

local function wrap(text, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    if line ~= "" and #line + 1 + #word > width then
      table.insert(lines, line)
      line = word
    else
      line = line == "" and word or line .. " " .. word
    end
  end
  table.insert(lines, line)
  return lines
end

local function is_flowchart(src)
  src = "\n" .. src
  return src:find("\n%s*flowchart%s") or src:find("\n%s*graph%s")
end

local function compat(content)
  content = "\n" .. content
  -- mermaid-ascii draws a flowchart's styling lines as boxes
  if is_flowchart(content) then
    for _, kw in ipairs({ "classDef", "class", "style", "linkStyle", "click" }) do
      content = content:gsub("\n[ \t]*" .. kw .. "[ \t][^\n]*", "")
    end
  end
  -- It can't parse Mermaid 11 participant shapes (`participant M@{ "type": "database", "alias": "x" }`), so render
  -- them as plain participants, keeping the alias. Only at a line start (after an optional `create`), so message and
  -- note text is left alone
  return (content:gsub("(\n%s*%a*%s*participant%s+)([^%s@]+)@(%b{})", function(kw, id, attrs)
    local alias = attrs:match('"alias"%s*:%s*"([^"]*)"')
    return kw .. id .. (alias and (" as " .. alias) or "")
  end)):sub(2)
end

-- A sideways (LR or RL) flowchart drawn top-down instead
local function top_down(src)
  return (("\n" .. src):gsub("(\n%s*)(%a+)(%s+)[LR][LR]", function(pre, kw, sp)
    if kw == "flowchart" or kw == "graph" then return pre .. kw .. sp .. "TD" end
  end)):sub(2)
end

local LABEL_WIDTH = 20
local closing = { ["["] = "]", ["("] = ")", ["{"] = "}" }

-- Flowchart node labels longer than LABEL_WIDTH wrapped onto lines. Edge labels (|…|) are left as is: mermaid-ascii
-- prints <br> in them
local function wrap_labels(src)
  local out, pos = {}, 1
  while true do
    local s = src:find("[|%[%({]", pos)
    if not s then break end
    local c = src:sub(s, s)
    local e, label = s, nil -- end of the part copied, and the wrapped shape that replaces it
    if c == "|" then
      e = src:find("[|\n]", s + 1) or #src
    elseif src:sub(s - 1, s - 1):find("[%w_]") then
      -- A node's shape, unless its brackets don't balance
      local shape = src:match("^%b" .. c .. closing[c], s)
      if shape then
        e = s + #shape - 1
        local text = shape:sub(2, -2)
        text = text:match('^"(.*)"$') or text
        -- Nested shapes like ([stadium]) or {{hexagon}} are left alone
        if #text > LABEL_WIDTH and not text:find("^[%[%({]") then
          label = c .. '"' .. table.concat(wrap(text, LABEL_WIDTH), "<br>") .. '"' .. closing[c]
        end
      end
    end
    table.insert(out, label and src:sub(pos, s - 1) .. label or src:sub(pos, e))
    pos = e + 1
  end
  table.insert(out, src:sub(pos))
  return table.concat(out)
end

-- Display width of the widest line (nvim_strwidth, as strdisplaywidth adds the current window's breakindent)
local function widest(lines)
  return vim.iter(lines):fold(1, function(w, l) return math.max(w, vim.api.nvim_strwidth(l)) end)
end

local function show(lines, content)
  close()
  local width = math.min(widest(lines), vim.o.columns - 2)
  -- Below the cursor like a hover doc if it fits, else above
  local cursor_row = vim.fn.win_screenpos(0)[1] + vim.fn.winline() - 1
  local below = vim.o.lines - vim.o.cmdheight - cursor_row
  local above = cursor_row - 1
  local south = #lines + 2 > below and above > below
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local origin = vim.api.nvim_get_current_win()
  local win = vim.api.nvim_open_win(buf, false, {
    relative = "cursor",
    anchor = south and "SW" or "NW",
    row = south and 0 or 1,
    col = 0,
    width = width,
    height = math.max(1, math.min(#lines, (south and above or below) - 2)),
    style = "minimal",
    border = "rounded",
    noautocmd = true,
  })
  float = { win = win, buf = buf, content = content, origin = origin }
  vim.wo[win].wrap = false
  -- Like LSP hovers: a jump (<C-o>), :e or :b can't load another buffer into the float
  vim.wo[win].winfixbuf = true
  vim.bo[buf].bufhidden = "wipe"
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, function()
      if vim.api.nvim_win_is_valid(origin) then vim.api.nvim_set_current_win(origin) else close() end
    end, { buffer = buf, nowait = true })
  end
  -- Sideways by half the float's width, in place of the global H/L buffer switch the float can't do
  vim.keymap.set("n", "H", "zH", { buffer = buf, desc = "Scroll half a screen left" })
  vim.keymap.set("n", "L", "zL", { buffer = buf, desc = "Scroll half a screen right" })
  vim.keymap.set("n", "<leader>mm", function()
    enabled = false
    vim.notify("Mermaid float off")
    if vim.api.nvim_win_is_valid(origin) then vim.api.nvim_set_current_win(origin) end
    close()
  end, { buffer = buf, desc = "Toggle Mermaid Float" })
  -- Leaving this float for any window but the markdown one closes it (unless a newer float replaced it meanwhile)
  vim.api.nvim_create_autocmd("WinLeave", {
    buffer = buf,
    callback = vim.schedule_wrap(function()
      if float.win == win and vim.api.nvim_get_current_win() ~= origin then close() end
    end),
  })
end

local function render(buf, content, max_width)
  local key = max_width .. "\0" .. content
  if cache[key] then return show(cache[key], content) end
  if pending[key] then return end
  pending[key] = true
  -- A flowchart wider than the window is redrawn top-down, then with its node labels wrapped, until one fits
  local tries = { compat(content) }
  if is_flowchart(tries[1]) then
    for _, f in ipairs({ top_down, wrap_labels }) do
      local src = f(tries[#tries])
      if src ~= tries[#tries] then table.insert(tries, src) end
    end
  end
  local function done(lines)
    pending[key] = nil
    cache[key] = lines
    -- It may have been turned off, or the cursor left the block or the block changed, while rendering
    if enabled and vim.api.nvim_get_current_buf() == buf and vim.fn.mode() == "n" and block_at_cursor(buf) == content then
      show(lines, content)
    end
  end
  local function try(i, prev)
    local cmd = { "mermaid-ascii", "-f", "-", "-p", "0", "-y", "2", "-x", "3", "--max-width", tostring(max_width) }
    vim.system(cmd, { stdin = tries[i], text = true }, vim.schedule_wrap(function(res)
      if res.code ~= 0 then
        if prev then return done(prev) end
        local msg = res.stderr:match('msg="(.*)"') or vim.trim(res.stderr)
        return done(wrap(msg:gsub('\\"', '"'), max_width))
      end
      local lines = vim.split(res.stdout, "\n", { trimempty = true })
      -- A redrawn one drops the rows that are only vertical lines: the gaps <br> leaves between label lines, and the
      -- empty stretches of edges, which become a ┬ right above a ▼
      if i > 1 then
        lines = vim.tbl_filter(function(l) return not l:gsub("│", ""):find("^%s*$") end, lines)
      end
      if widest(lines) > max_width and tries[i + 1] then return try(i + 1, lines) end
      done(lines)
    end))
  end
  try(1)
end

local function update(buf)
  if not enabled or vim.fn.mode() ~= "n" then return close() end
  local content = block_at_cursor(buf)
  if not content then return close() end
  local current = vim.api.nvim_get_current_win()
  if float_open() and float.content == content and float.origin == current then return end
  close()
  local max_width = vim.api.nvim_win_get_width(current) - vim.fn.getwininfo(current)[1].textoff - 4
  render(buf, content, math.max(max_width, 20))
end

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("mermaid_float", { clear = true }),
  pattern = "markdown",
  callback = function(args)
    local buf = args.buf
    local group = vim.api.nvim_create_augroup("mermaid_float_" .. buf, { clear = true })
    vim.api.nvim_create_autocmd({ "CursorMoved", "TextChanged" }, { group = group, buffer = buf, callback = function() update(buf) end })
    vim.api.nvim_create_autocmd({ "InsertEnter", "BufHidden" }, { group = group, buffer = buf, callback = close })
    -- Leaving for the float itself keeps it; anywhere else closes it (unless a newer float replaced it meanwhile)
    vim.api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, {
      group = group,
      buffer = buf,
      callback = function()
        local win = float.win
        vim.schedule(function()
          if float.win == win and vim.api.nvim_get_current_win() ~= win then close() end
        end)
      end,
    })
    -- Floats come last in <C-w>w order, so with splits it would reach another split first: go into the float instead
    for _, key in ipairs({ "<C-w>w", "<C-w><C-w>" }) do
      vim.keymap.set("n", key, function()
        local float_here = float_open() and float.origin == vim.api.nvim_get_current_win()
        if vim.v.count == 0 and float_here then
          vim.api.nvim_set_current_win(float.win)
        else
          vim.cmd({ cmd = "wincmd", args = { "w" }, count = vim.v.count > 0 and vim.v.count or nil })
        end
      end, { buffer = buf, desc = "Next window (Mermaid float first)" })
    end
    vim.keymap.set("n", "<leader>mm", function()
      enabled = not enabled
      vim.notify("Mermaid float " .. (enabled and "on" or "off"))
      update(buf)
    end, { buffer = buf, desc = "Toggle Mermaid Float" })
  end,
})
