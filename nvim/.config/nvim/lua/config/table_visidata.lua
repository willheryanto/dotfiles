-- <leader>mv opens the markdown table under the cursor in VisiData, read-only, in a float: v wraps the cursor row to its
-- text, Enter shows a whole row, Ctrl+O a whole cell in nvim (wrapped), _ widens a column, q goes back or quits.
if vim.fn.executable("vd") == 0 then return end

-- Lines of the pipe table at the cursor, or nil
local function table_at_cursor(buf)
  local parser = vim.treesitter.get_parser(buf, "markdown", { error = false })
  if not parser then return end
  local root = parser:parse()[1]:root()
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local col = (vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]:find("%S") or 1) - 1
  local node = root:named_descendant_for_range(row, col, row, col)
  while node and node:type() ~= "pipe_table" do
    node = node:parent()
  end
  if not node then return end
  local sr, _, er, ec = node:range()
  return vim.api.nvim_buf_get_lines(buf, sr, ec == 0 and er or er + 1, false)
end

-- Cells of a table line, split on unescaped pipes
local function cells(line)
  line = vim.trim(line):gsub("\\|", "\1"):gsub("^|", ""):gsub("|$", "")
  return vim.tbl_map(function(cell)
    return vim.trim(cell:gsub("\1", "|"):gsub("\t", " "))
  end, vim.split(line, "|", { plain = true }))
end

local function open(buf)
  local lines = table_at_cursor(buf)
  if not lines then return vim.notify("No table under the cursor", vim.log.levels.WARN) end
  local tsv = {}
  for i, line in ipairs(lines) do
    -- The second line is the header's delimiter row
    if i ~= 2 then table.insert(tsv, table.concat(cells(line), "\t")) end
  end
  local file = vim.fn.tempname() .. ".tsv"
  vim.fn.writefile(tsv, file)
  -- visidata.py sizes a wrapped (v) row to its text, up to default-height. A row taller than VisiData's screen isn't
  -- drawn at all, so cap it below the float's height minus VisiData's menu, header and status
  local height = math.max(4, math.floor(vim.o.lines * 0.95) - 6)
  local rc = vim.fn.stdpath("config") .. "/visidata.py"
  local cmd = { "vd", "--config", rc, "--default-height", tostring(height), "-f", "tsv", file }
  -- Ctrl+O opens a cell in $EDITOR, which VisiData splits on spaces: hence the space-free way to turn on wrap
  Snacks.terminal.open(cmd, {
    env = { EDITOR = "nvim -c let&l:wrap=1" },
    win = { width = 0.95, height = 0.95, border = "rounded" },
  })
end

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("table_visidata", { clear = true }),
  pattern = "markdown",
  callback = function(args)
    vim.keymap.set("n", "<leader>mv", function() open(args.buf) end, { buffer = args.buf, desc = "Table in VisiData" })
  end,
})
