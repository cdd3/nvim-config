-- An explicit spelling navigation context, independent of the spelling highlight option.
-- Normal search mappings (including hlslens) delegate to this module while active.
local M = {}

function M.active()
  return vim.w.spell_navigation == true and vim.wo.spell
end

function M.stop()
  vim.w.spell_navigation = false
end

function M.jump(backward)
  local motion = backward and "[s" or "]s"
  vim.cmd("normal! " .. vim.v.count1 .. motion)
end

function M.start(backward)
  vim.opt_local.spell = true
  vim.w.spell_navigation = true
  vim.cmd("nohlsearch")
  vim.notify("Spelling navigation: n/N to repeat, Esc or text search to exit")
  M.jump(backward)
end

return M
