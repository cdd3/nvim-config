local api = vim.api
local keymap = vim.keymap

local hlslens = require("hlslens")
local spell_navigation = require("spell-navigation")

hlslens.setup {
  calm_down = true,
  nearest_only = true,
}

local activate_hlslens = function(direction)
  local cmd = string.format("normal! %s%szzzv", vim.v.count1, direction)
  local status, msg = pcall(vim.cmd, cmd)

  -- Deal with the case that there is no such pattern in current buffer.
  if not status then
    -- Other ordinary search errors (such as no previous pattern) are possible.
    local start_idx = string.find(msg, "E486", 1, true)
    local msg_part = start_idx and string.sub(msg, start_idx) or msg
    api.nvim_echo({ { msg_part } }, true, { err = true })
    return
  end

  hlslens.start()
end

keymap.set("n", "n", "", {
  callback = function()
    if spell_navigation.active() then
      spell_navigation.jump(false)
    else
      activate_hlslens("n")
    end
  end,
})

keymap.set("n", "N", "", {
  callback = function()
    if spell_navigation.active() then
      spell_navigation.jump(true)
    else
      activate_hlslens("N")
    end
  end,
})

local check_cursor_word = function()
  local cursor_word = vim.fn.expand("<cword>")
  local result = cursor_word == ""
  if result then
    local msg = "E348: No string under cursor"
    api.nvim_echo({ { msg } }, true, { err = true })
  end

  return result, cursor_word
end

keymap.set("n", "*", "", {
  callback = function()
    spell_navigation.stop()
    local cursor_word_empty, cursor_word = check_cursor_word()
    if cursor_word_empty then
      return
    end

    local cmd = string.format([[normal! /\v<%s>]], cursor_word)

    -- In order to say that we are pressing Enter key, instead of typing literally the character,
    -- we need to replace special notation with their internal representation.
    local escaped_enter = vim.api.nvim_replace_termcodes("<CR>", true, false, true)

    -- character `N` is used to keep the cursor when pressing `*`
    local full_cmd = cmd .. escaped_enter .. "N"
    vim.fn.execute(full_cmd)
    hlslens.start()
  end,
})
keymap.set("n", "#", "", {
  callback = function()
    spell_navigation.stop()
    local cursor_word_empty, cursor_word = check_cursor_word()
    if cursor_word_empty then
      return
    end

    local cmd = string.format([[normal! ?\v<%s>]], cursor_word)
    local escaped_enter = vim.api.nvim_replace_termcodes("<CR>", true, false, true)

    local full_cmd = cmd .. escaped_enter .. "N"
    vim.fn.execute(full_cmd)
    hlslens.start()
  end,
})
