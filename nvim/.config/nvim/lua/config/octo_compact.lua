-- Octo review layout for a narrow terminal (the iPhone through Rex is 69 columns): the two sides of the diff
-- stacked, and the file panel a float that <localleader>b / <localleader>e show. A wide terminal keeps octo's own
-- layout.
local Layout = require("octo.reviews.layout").Layout
local FilePanel = require("octo.reviews.file-panel").FilePanel

local M = {}

-- the Mac's narrowest pane is 112 columns
local function compact() return vim.o.columns < 100 end

local function is_float(win) return vim.api.nvim_win_get_config(win).relative ~= "" end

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
  vim.opt.diffopt:remove({ "followwrap", "foldcolumn:0" })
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

-- Put the review in the layout that fits the terminal; its tab must be the current one
function M.arrange(layout)
  local left, right = layout.left_winid, layout.right_winid
  if not (vim.api.nvim_win_is_valid(left) and vim.api.nvim_win_is_valid(right)) then return end
  local panel = layout.file_panel
  local stacked = vim.fn.win_screenpos(left)[1] ~= vim.fn.win_screenpos(right)[1]
  -- a docked panel toggled off stays off
  if stacked == compact() and floating(panel) == compact() then return style_layout(layout) end
  local cur = vim.api.nvim_get_current_win()
  panel:close()
  -- inside the slot the two share, so a pane beside them stays where it is
  vim.fn.win_splitmove(right, left, { vertical = not compact(), rightbelow = true })
  -- the docked panel splits off the current window
  vim.api.nvim_set_current_win(left)
  panel:open()
  vim.api.nvim_set_current_win(vim.api.nvim_win_is_valid(cur) and cur or right)
  style_layout(layout)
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
    M.arrange(layout)
    local panel = layout.file_panel
    if floating(panel) then
      local hidden = vim.api.nvim_win_get_config(panel.winid).hide
      vim.api.nvim_win_set_config(panel.winid, float_config(panel, hidden))
    end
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

return M
