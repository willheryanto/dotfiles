return {
  "christoomey/vim-tmux-navigator",
  lazy = false,
  init = function()
    vim.g.tmux_navigator_no_mappings = 1
  end,
  config = function()
    -- Terminal mode: only navigate in non-floating terminals
    local function term_navigate(direction, key)
      return function()
        -- Floating windows pass the key to the program (use tmux prefix instead)
        if vim.api.nvim_win_get_config(0).relative ~= "" then
          return key
        end
        return "<Cmd>stopinsert | TmuxNavigate" .. direction .. "<CR>"
      end
    end

    vim.keymap.set("t", "<C-h>", term_navigate("Left", "<C-h>"), { expr = true, desc = "Navigate left" })
    vim.keymap.set("t", "<C-j>", term_navigate("Down", "<C-j>"), { expr = true, desc = "Navigate down" })
    vim.keymap.set("t", "<C-k>", term_navigate("Up", "<C-k>"), { expr = true, desc = "Navigate up" })
    vim.keymap.set("t", "<C-l>", term_navigate("Right", "<C-l>"), { expr = true, desc = "Navigate right" })
  end,
}
