" Preserve the runtime's comment boundaries and TODO highlighting.
" The bundled YAML comment group does not contain @Spell.
syntax clear yamlComment
syntax region yamlComment display oneline start='\%\(^\|\s\)#' end='$' contains=yamlTodo,@Spell
