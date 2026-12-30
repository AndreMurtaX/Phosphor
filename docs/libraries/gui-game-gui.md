# gui-game-gui — games in a program that has windows too

`host/gui/libs/PhosphorGameGui.pas` · 1 functions · GUI package: registered
whenever the host can bring a widgetset up

## What it is for

The [game](game.md) package knows nothing of windows and controls. This is where the two
meet: a sprite from a picture the program drew itself, and the rules that keep a game and
the forms of one program out of each other's way.

## Functions

| function | what it answers |
| --- | --- |
| `sprite@(g@, bm@) → handle` | a sprite of the game `g@` with what the [bitmap](gui-bitmap.md) `bm@` shows now, its transparency included. The bitmap can be changed or freed afterwards: the sprite has its own copy. `0`, with `game_error()` at `1`, when either is not what it should be |

## A worked example

```basic
b@ = bitmap@(32, 32)
canvas_brushcolor@(b@, color("$FF00FF"))
canvas_clear@(b@)
canvas_brushcolor@(b@, color("$00C8FF"))
canvas_ellipse@(b@, 2, 2, 30, 30)
bitmap_transparent@(b@, color("$FF00FF"))     : rem that colour is not seen

g@ = game_open@("A ball", 320, 200)
ball@ = sprite_move@(sprite@(g@, b@), 160, 100)
while game_step?(g@)
  sprite_turn@(ball@, 1)
end while
game_close@(g@)
```

## Notes

- **A game is not a form.** `game_open@` **raises** while a form is shown. While a game is
  open, `form_show@`, `form_showmodal`, `app_run`, and `control_visible@` or `control_set@`
  on a form **raise**, and no `timer@` ticks. Making forms and controls, and hiding them, is
  allowed; so are `msgbox` and the file dialogs.
- **When the game closes** everything is as it was: forms can be shown, and the timers that
  were on tick again.
