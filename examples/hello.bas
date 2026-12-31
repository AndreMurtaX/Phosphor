let name$ = "andré murta"
println "Name: ";name$
println "Proper name: ";proper$(name$)
println "Upper name: ";ucase$(name$)
println "Upper name (UNICODE): ";aucase$(name$)
let name$ = proper$(name$) ' Now it will be: André Murta
println "Swap chars: ";swapcase$(name$)
end

