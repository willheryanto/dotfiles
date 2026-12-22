-- Octo review layout for where side by side would leave each side too narrow (the iPhone through Rex, unfolded and in
-- portrait too, or a Claude pane beside the diffs): the two sides of the diff stacked, and the file panel a float
-- that <localleader>b / <localleader>e show. Otherwise octo's own layout.
local Layout = require("octo.reviews.layout").Layout
local FilePanel = require("octo.reviews.file-panel").FilePanel

local M = {}

local function is_float(win) return vim.api.nvim_win_get_config(win).relative ~= "" end

-- the columns the diffs have: a Claude pane split beside them takes its width and the separator
local function diff_columns()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local width = vim.api.nvim_win_get_width(win)
    -- one as wide as the screen is above or below them
    if vim.w[win].octo_claude_pane and not is_float(win) and width < vim.o.columns then
      return vim.o.columns - width - 1
    end
  end
  return vim.o.columns
end

-- the most lines seen at each width: the phone's keyboard takes about 30, and the layout must not flip with it
local most = {}

-- tall and not wide: side by side would give each side under 80 columns, stacked gives each about 30 lines or more
local function tall()
  local columns = vim.o.columns
  most[columns] = math.max(most[columns] or 0, vim.o.lines)
  return columns < 160 and most[columns] > 65
end

-- the Mac's narrowest pane is 112 columns: side by side there, unless the Claude pane takes some of them.
-- tall() goes first, as it has to see every size
local function compact() return tall() or diff_columns() < 100 end

local function floating(panel) return panel:is_open() and is_float(panel.winid) end

local function float_config(panel, hide)
  return {
    relative = "editor",
    row = 1,
    col = 1,
    width = vim.o.columns - 4,
    -- the files, the title and the three lines of the shown range
    height = math.max(3, math.min(#panel.files + 4, vim.o.lines - 6)),
    border = "rounded",
    title = " Files ",
    hide = hide,
    -- <C-w>w skips it while hidden
    focusable = not hide,
  }
end

local function show(panel)
  vim.api.nvim_win_set_config(panel.winid, float_config(panel, false))
  vim.api.nvim_set_current_win(panel.winid)
end

-- The float is hidden, never closed: octo only moves between files while the panel is open
local open = FilePanel.open
function FilePanel:open()
  if not compact() then return open(self) end
  if not self:buf_loaded() then self:init_buffer() end
  if self:is_open() then return end
  self.winid = vim.api.nvim_open_win(self.bufid, false, float_config(self, true))
  for k, v in pairs(FilePanel.winopts) do
    vim.api.nvim_set_option_value(k, v, { win = self.winid, scope = "local" })
  end
end

-- Whether the panel is the float, which is made again if it was closed (<C-w>o, :close)
local function float(panel)
  if compact() and not panel:is_open() then panel:open() end
  return floating(panel)
end

local toggle = FilePanel.toggle
function FilePanel:toggle()
  if not float(self) then return toggle(self) end
  if vim.api.nvim_win_get_config(self.winid).hide then return show(self) end
  -- leaving it hides it
  vim.cmd.wincmd("p")
  -- the window it was shown from is gone; with the head diff gone too it stays up, and picking a file recovers
  if vim.api.nvim_get_current_win() == self.winid then
    pcall(vim.api.nvim_set_current_win, require("octo.reviews").get_current_layout().right_winid)
  end
end

local focus = FilePanel.focus
function FilePanel:focus(open_if_closed)
  if float(self) then return show(self) end
  return focus(self, open_if_closed)
end

-- Compact gives the code the columns the diff's fold column takes and wraps long lines. :diffthis, which octo runs
-- on every file it loads, sets the fold column from 'diffopt' and turns 'wrap' off unless 'diffopt' has followwrap, so
-- those two are kept there; the window options are set here and again whenever a buffer is shown in a diff window.
local function diffopt()
  -- :set, as vim.opt's remove() leaves followwrap behind
  vim.cmd("set diffopt-=followwrap diffopt-=foldcolumn:0")
  if compact() then vim.opt.diffopt:append({ "followwrap", "foldcolumn:0" }) end
end

local function style(win)
  -- local only: vim.wo would set the global value too
  local function set(k, v) vim.api.nvim_set_option_value(k, v, { win = win, scope = "local" }) end
  if compact() then
    set("foldcolumn", "0")
    set("wrap", true)
    set("linebreak", true)
    set("breakindent", true)
  -- a diff window styled compact: back to what diff mode gives, the fold column and no wrap. Not by :diffthis, which
  -- closes the folds the user opened
  elseif vim.wo[win].diff and (vim.wo[win].wrap or vim.wo[win].foldcolumn == "0") then
    set("foldcolumn", "2")
    set("wrap", false)
    set("linebreak", vim.go.linebreak)
    set("breakindent", vim.go.breakindent)
  end
end

local function style_layout(layout)
  diffopt()
  style(layout.left_winid)
  style(layout.right_winid)
end

local function spot(win)
  return { win = win, buf = vim.api.nvim_win_get_buf(win), cursor = vim.api.nvim_win_get_cursor(win) }
end

-- its window is still there and shows the same buffer
local function shows(at) return vim.api.nvim_win_is_valid(at.win) and vim.api.nvim_win_get_buf(at.win) == at.buf end

-- Where the user reads: the side last entered and the cursor there. `back` is the place from before a resize, which
-- moves the cursor into the smaller window
local function reading(layout)
  local at = layout.back or layout.read
  if at and shows(at) then return at end
  local win = layout.right_winid
  if vim.api.nvim_win_is_valid(win) then return spot(win) end
end

-- Put the cursor back on that line, in view, and line the other side up: a scroll down and up again does it as diff
-- mode does, with the filler lines (:syncbind doesn't), but can move the cursor
local function place(layout, at)
  if not shows(at) then return end
  -- the buffer may have lost lines since
  at.cursor[1] = math.min(at.cursor[1], vim.api.nvim_buf_line_count(at.buf))
  vim.api.nvim_win_call(at.win, function()
    vim.api.nvim_win_set_cursor(at.win, at.cursor)
    -- scrolls to it now, not at the next redraw
    vim.fn.line("w0")
    vim.cmd([[exe "normal! \<C-e>\<C-y>"]])
    vim.api.nvim_win_set_cursor(at.win, at.cursor)
  end)
  layout.read = at
end

-- Put the review in the layout that fits its room; its tab must be the current one
function M.arrange(layout)
  local left, right = layout.left_winid, layout.right_winid
  if not (vim.api.nvim_win_is_valid(left) and vim.api.nvim_win_is_valid(right)) then return end
  local panel = layout.file_panel
  local stacked = vim.fn.win_screenpos(left)[1] ~= vim.fn.win_screenpos(right)[1]
  -- a docked panel toggled off stays off, also when the layout comes back from compact
  if layout.compact == false then layout.panel_off = not panel:is_open() end
  -- what it was last arranged for
  layout.compact = compact()
  if stacked == compact() and floating(panel) == compact() then return style_layout(layout) end
  local cur = vim.api.nvim_get_current_win()
  local at = reading(layout)
  -- 'screen' would scroll the side that moves down the screen
  local splitkeep = vim.o.splitkeep
  vim.o.splitkeep = "topline"
  panel:close()
  -- inside the slot the two share, so a pane beside them stays where it is
  vim.fn.win_splitmove(right, left, { vertical = not compact(), rightbelow = true })
  -- the docked panel splits off the current window
  vim.api.nvim_set_current_win(left)
  if compact() or not layout.panel_off then panel:open() end
  -- by way of the side read: closing the pane goes back to the window before it
  vim.api.nvim_set_current_win(at.win)
  if vim.api.nvim_win_is_valid(cur) then vim.api.nvim_set_current_win(cur) end
  vim.o.splitkeep = splitkeep
  style_layout(layout)
  place(layout, at)
end

local init_layout = Layout.init_layout
function Layout:init_layout()
  init_layout(self)
  M.arrange(self)
end

local recover_layout = Layout.recover_layout
function Layout:recover_layout(state)
  recover_layout(self, state)
  M.arrange(self)
end

local group = vim.api.nvim_create_augroup("octo_compact", { clear = true })

-- the terminal changes size when the other device takes it over, and when the phone's keyboard shows
vim.api.nvim_create_autocmd({ "VimResized", "TabEnter" }, {
  group = group,
  callback = function()
    diffopt()
    local layout = require("octo.reviews").get_current_layout()
    if not (layout and layout.ready) then return end
    layout.back = reading(layout)
    M.arrange(layout)
    -- after the other VimResized handlers, which can move the cursor again; what they schedule comes by WinResized
    vim.schedule(function()
      local at = layout.back
      layout.back = nil
      if at then place(layout, at) end
    end)
    local panel = layout.file_panel
    if floating(panel) then
      local hidden = vim.api.nvim_win_get_config(panel.winid).hide
      vim.api.nvim_win_set_config(panel.winid, float_config(panel, hidden))
    end
  end,
})

-- WinScrolled: the wheel moves the cursor of a side without entering it. Not between a resize and place()
vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "WinScrolled" }, {
  group = group,
  callback = function()
    local layout = require("octo.reviews").get_current_layout()
    if not layout or layout.back then return end
    local left, right = layout.left_winid, layout.right_winid
    local cur, scrolled = vim.api.nvim_get_current_win(), vim.v.event
    -- the current side, else the one read last if it scrolled, else the other
    local sides = layout.read and layout.read.win == right and { right, left } or { left, right }
    if cur == left or cur == right then sides = { cur } end
    for _, win in ipairs(sides) do
      local by = scrolled[tostring(win)]
      -- a window that only changed size counts as scrolled too, and a thread is not the code being read
      if win == cur or (by and by.width == 0 and by.height == 0 and vim.wo[win].diff) then
        layout.read = spot(win)
        return
      end
    end
  end,
})

-- the Claude pane opens and closes without VimResized. Only when the answer changes, so that a split of the user's
-- own stays; arrange() records the answer, so the resizes it makes itself end here
vim.api.nvim_create_autocmd("WinResized", {
  group = group,
  callback = function()
    local layout = require("octo.reviews").get_current_layout()
    if layout and layout.ready and layout.compact ~= compact() then M.arrange(layout) end
  end,
})

-- a buffer shown again in a diff window comes back with the window options it had when it was last shown
vim.api.nvim_create_autocmd("BufWinEnter", {
  group = group,
  callback = function()
    if not compact() then return end
    local layout = require("octo.reviews").get_current_layout()
    local win = vim.api.nvim_get_current_win()
    -- not layout.ready: octo sets it only after the first file is in the windows
    if layout and (win == layout.left_winid or win == layout.right_winid) then style(win) end
  end,
})

-- picking a file, or anything else that leaves the float, hides it
vim.api.nvim_create_autocmd("WinLeave", {
  group = group,
  callback = function()
    local win = vim.api.nvim_get_current_win()
    if vim.bo.filetype == "octo_panel" and is_float(win) then
      -- fails when it is leaving because it closes
      pcall(vim.api.nvim_win_set_config, win, { hide = true, focusable = false })
    end
  end,
})

-- the size at load counts as seen
tall()

return M
