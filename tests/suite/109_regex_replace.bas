rem regex_replace$ -- expected strings written out by hand.
test_case("regex/replace")
assert_eq(regex_replace$("[0-9]+", "a1b22c", "#"), "a#b#c", "every match, not the first")
assert_eq(regex_replace$("x", "abc", "#"), "abc", "no match leaves the text")
assert_eq(regex_replace$("b", "abc", ""), "ac", "an empty replacement deletes")
assert_eq(regex_replace$("abc", "abc", "z"), "z", "the whole text")
assert_eq(regex_replace$("a", "", "z"), "", "an empty text")
assert_eq(regex_replace$("a", "aaa", "aa"), "aaaaaa", "what was written is not searched again")

test_case("regex/replace_groups")
assert_eq(regex_replace$("([0-9]+)-([0-9]+)", "10-20 30-40", "$2-$1"), "20-10 40-30", "groups by number")
assert_eq(regex_replace$("[a-z]+", "ab cd", "<$0>"), "<ab> <cd>", "$0 is the match")
assert_eq(regex_replace$("(a)", "a", "${1}0"), "a0", "braces end the number")
assert_eq(regex_replace$("(a)", "a", "$10"), "a0", "without braces it is one digit")
assert_eq(regex_replace$("(a)", "a", "[$5]"), "[]", "no such group is empty")
assert_eq(regex_replace$("(a)|(b)", "ab", "[$2]"), "[][b]", "a group that took no part is empty")
assert_eq(regex_replace$("a", "a", "$$1"), "$1", "a doubled dollar is one dollar")
assert_eq(regex_replace$("a", "a", "$"), "$", "a dollar alone is itself")
assert_eq(regex_replace$("a", "a", "$x ${ ${1 ${}"), "$x ${ ${1 ${}", "and so is one that names no group")
assert_eq(regex_replace$("a", "a", "c:\\new\\t"), "c:\\new\\t", "a backslash is only a backslash")

test_case("regex/replace_empty")
rem A match of nothing sits between characters: before a, and before b, and so on.
assert_eq(regex_replace$("^", "ab", ">"), ">ab", "the start of the text")
assert_eq(regex_replace$("$", "ab", "<"), "ab<", "the end of the text")
rem e-acute is two bytes; a mark between them would break the character.
e$ = chr$(233)
rem Three places: before e-acute, the x itself, and the end. Python's re.sub agrees.
assert_eq(regex_replace$("^|x*", e$ + "x", "-"), "-" + e$ + "--", "never inside a character")
assert_eq(regex_replace$(e$, "caf" + e$, "e"), "cafe", "a character outside ASCII")

test_case("regex/replace_errors")
seen$ = ""
on error goto bad
r$ = regex_replace$("(", "a", "b")
on error goto 0
assert_true(instr(seen$, "regex error:") = 1, "a broken pattern raises: " + seen$)
end

bad:
seen$ = errmsg$()
resume next
