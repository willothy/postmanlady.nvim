" Syntax highlighting for the postmanlady.nvim request form buffer.
" The buffer holds a request as the stacked form defined by lua/postmanlady/ui/form.lua.

if exists('b:current_syntax')
  finish
endif

" Section headers: a line beginning with the accent bar.
syntax match pmlSectionBar /▎/ contained
syntax match pmlSection /^\s*▎.*$/ contains=pmlSectionBar

" The HTTP method at the very start of the request line.
syntax match pmlMethod /^\%(GET\|POST\|PUT\|PATCH\|DELETE\|HEAD\|OPTIONS\)\>/

" Comments / disabled rows.
syntax match pmlComment /^\s*#.*$/

" Keys in indented `key: value` and `key = value` rows.
syntax match pmlKey /^\s\+[A-Za-z0-9._-]\+\ze\s*[:=]/

" URLs and environment variable references, anywhere.
syntax match pmlUrl /\<https\?:\/\/\S\+/ containedin=ALL
syntax match pmlVariable /{{[^}]*}}/ containedin=ALL

highlight default link pmlSection Title
highlight default link pmlSectionBar Special
highlight default link pmlMethod Function
highlight default link pmlComment Comment
highlight default link pmlKey Identifier
highlight default link pmlUrl Underlined
highlight default link pmlVariable Special

let b:current_syntax = 'postmanlady-editor'
