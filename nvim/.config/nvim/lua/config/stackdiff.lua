local function stack_layers()
  local res = vim.system({ "gh", "stack", "view", "--json" }, { text = true }):wait()
  if res.code ~= 0 then
    vim.notify(res.stderr, vim.log.levels.ERROR)
    return nil
  end
  local stack = vim.json.decode(res.stdout)
  local layers, parent = {}, stack.trunk
  for _, b in ipairs(stack.branches) do
    if not b.isMerged then
      table.insert(layers, { name = b.name, parent = parent, pr = b.pr and b.pr.number, current = b.isCurrent })
      parent = b.name
    end
  end
  return layers
end

vim.api.nvim_create_user_command("StackDiff", function()
  local layers = stack_layers()
  if not layers then return end
  local by_label, labels = {}, {}
  for i, l in ipairs(layers) do
    local label = ("%d %s %s%s"):format(i, l.current and "*" or " ", l.name, l.pr and (" #" .. l.pr) or "")
    by_label[label] = l
    table.insert(labels, label)
  end
  require("fzf-lua").fzf_exec(labels, {
    prompt = "Stack layer> ",
    actions = {
      ["default"] = function(selected)
        local l = by_label[selected[1]]
        -- The checked-out layer diffs against the working tree so the right pane is the real file with LSP (gd)
        if l then vim.cmd(("CodeDiff %s...%s"):format(l.parent, l.current and "" or l.name)) end
      end,
    },
  })
end, { desc = "CodeDiff a gh-stack layer against its parent" })
