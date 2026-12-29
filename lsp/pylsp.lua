-- Python LSP Server is already installed by the Windows setup script.
return {
  cmd = { "pylsp" },
  filetypes = { "python" },
  root_markers = { { "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "Pipfile" }, ".git" },
  workspace_required = false,
}
