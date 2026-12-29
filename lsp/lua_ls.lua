-- Native base configuration; after/lsp/lua_ls.lua supplies local settings.
return {
  cmd = { "lua-language-server" },
  filetypes = { "lua" },
  root_markers = { { ".luarc.json", ".luarc.jsonc" }, { ".stylua.toml", "stylua.toml", ".luacheckrc" }, ".git" },
  workspace_required = false,
}
