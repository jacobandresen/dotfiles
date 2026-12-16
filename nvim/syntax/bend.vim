" Vim syntax file for Bend / Bend2
if exists("b:current_syntax")
  finish
endif

syn case match

syn keyword bendKeyword def match case if else return let bend fork with
syn keyword bendBoolean true false
syn keyword bendBuiltin print contains
syn match bendComment "//.*$"
syn region bendString start='"' skip='\\.' end='"'
syn region bendString start="'" skip="\\." end="'"
syn match bendNumber "\<\d\+\>"
syn match bendOperator "[-+*/=<>!]\+\|==\|!=\|<=\|>=\|->"
syn match bendFunction "\<def\>\s\+\zs[A-Za-z_][A-Za-z0-9_]*"
syn match bendField "\.\zs[A-Za-z_][A-Za-z0-9_]*"

hi def link bendKeyword Keyword
hi def link bendBoolean Boolean
hi def link bendBuiltin Function
hi def link bendComment Comment
hi def link bendString String
hi def link bendNumber Number
hi def link bendOperator Operator
hi def link bendFunction Function
hi def link bendField Identifier

let b:current_syntax = "bend"
