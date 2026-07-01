" Syntax highlighting for the postmanlady.nvim request editor buffer.
" The buffer holds a request in the DSL defined by lua/postmanlady/request.lua.

if exists('b:current_syntax')
  finish
endif

" Request name marker: ### followed by a name.
syntax match pmlName /^###.*$/

" Comments: lines beginning with a single '#'.
syntax match pmlComment /^#\%(#\)\@!.*$/

" The HTTP method at the start of the request line.
syntax match pmlMethod /^\s*\<\%(GET\|POST\|PUT\|PATCH\|DELETE\|HEAD\|OPTIONS\)\>/

" Header names: a token followed by a colon at the start of a line.
syntax match pmlHeaderName /^[A-Za-z0-9-]\+\ze:/

" URLs anywhere on a line.
syntax match pmlUrl /\<https\?:\/\/\S\+/

" Environment variable references.
syntax match pmlVariable /{{[^}]*}}/ containedin=ALL

highlight default link pmlName Title
highlight default link pmlComment Comment
highlight default link pmlMethod Function
highlight default link pmlHeaderName Identifier
highlight default link pmlUrl Underlined
highlight default link pmlVariable Special

let b:current_syntax = 'postmanlady-request'
