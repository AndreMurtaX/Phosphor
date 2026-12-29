rem Packed by scripts/test-games.{ps1,sh} with --assets tests/games/pack/art, and run from
rem another folder: its files and SDL's three libraries must have come along. 12 by 5 is the size of
rem art/deep/bar.png.
g@ = game_open@("packed", 40, 30)
println "game "; ishandle?(g@); " "; game_errmsg$()
s@ = sprite@(g@, "art/deep/bar.png")
println "picture "; sprite_width(s@); " by "; sprite_height(s@); " "; game_errmsg$()
n@ = callfunc@("SOUND@", g@, "art/deep/tick.flac")
println "sound "; ishandle?(n@); " "; game_errmsg$()
t@ = callfunc@("Font@", g@, "art/deep/box.ttf", 10)
println "font "; ishandle?(t@); " "; game_errmsg$()
game_close@(g@)
rem By name, and in capitals: pack has to see those too.
