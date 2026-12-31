# Ballista and Brenner on demand

Player against player matches you can start whenever you like. Bot players fill both sides, and real players can take
a bot's place at any time. On the hub, matches also start at set times for everyone online.

## Playing

1. Type `!pvp`, or talk to a Pursuivant (Ru'Lude Gardens, Port Bastok, Windurst Waters, Northern San d'Oria, Aht Urhgan
   Whitegate) and pick **Play now**.
2. Pick Ballista or Brenner, the side size, the level cap and the length, then **Start**. You are sent to the field.
3. One minute of briefing, then the match.
4. After the result you are paid and sent back where you came from.

Everyone online on the same server is told about a new match and joins it with `!pvp`, picking a side. A full side gives
up its least useful bot. `!pvp` in a match lets you leave; you cannot come back to the same match.

Knocked out, you get up where you fell after 30 seconds, 15 more each time. Return to camp resets that wait. `/sprint`
runs faster for ten seconds. Your own squad waits where it is until you are back. A knock-out in a match costs no
experience, and does not count for Steel, Silver or permadeath characters.

### Ballista (Diorama Abdhaljs-Ghelsba)

- `/quarry` digs. You find petras and temporary items, petras mostly away from the rook.
- Knocking out someone from the other side gives you and the teammates near you Gate Breach.
- With petras and Gate Breach, use the rook from within five yalms to score. It stands halfway between the camps. One
  throw takes up to five petras.
- The petras you hold are lost when you fall, and stop you from sprinting.

### Brenner (Abdhaljs Isle-Purgonorgo)

- Each side has burners, 2 up to four players a side and 4 above that. Half of them are lit at the start.
- Beat down a lit burner of the other side. Its flame then lies open for 30 seconds: use it to take it (2 points).
- Carry the flame to a cold burner of your own side and use that to light it (1 point). You are a little slower with a
  flame and cannot sprint. Fall, and the flame flies back.
- All of your side's burners lit for three minutes wins at once. When time runs out, the most points win.
- After 12 seconds a side can close its own open burner again. A burner left alone for 25 seconds recovers.
- A Posten guards each burner. It goes for anyone from the other side who comes near, and is back 90 seconds after it
  falls.
- `/quarry` finds petras and temporary items. A damaged burner of your side takes a petra from you when you stand near
  it, and recovers a fifth of its health.

## Matches at set times

On the hub only, unless `schedule.worlds` in `lua/ballista_data.lua` says otherwise. Every hour on the hour one match for
everyone, Ballista and Brenner in turn, with a different level cap every two hours. The list opens ten minutes before.
`!pvp` signs you up, and at its time you are taken there. Sides are dealt out by level. Bots fill each side up to four where
the server has bots, and one more evens out an odd number of players. Without bots it takes two players.

On a server without bots, **Start** in `!pvp` calls for players and waits three minutes for them.

## Bots

A match takes bot players who are free: in no party, no fight and no battlefield, and nobody's squad mate. With a level cap
it takes bots at the cap or over, down to ten levels under it. Without one it takes bots within ten levels of you. When too few
are free, the match is smaller and you are told.

In Ballista half of each side hunts and half digs. In Brenner a third keeps the burners and the rest raid. They follow the
engine's rules and waiting times, like you.

## Rewards

- Ballista pays Ballista Points, Brenner pays Brenner Marks. Either way: what you earned in the match (2 for a knock-out,
  the same player once in five minutes, and more for petras, flames and burners), then 60 for a win or 30 for a loss or a
  draw. You can hold 2,000 of each.
- Experience: 200 to 500 for a 30 minute match by level, and a share of it for a shorter one.
- `!pvp`, **Rewards** opens a shop for each. Their costumes and look weapons are given out nowhere else on this server, go
  into Mog Wardrobe 8, and are bought once. Supplies (Dragon Chronicles, shihei and more) cost points every time.

## Files

| File | What it does |
| --- | --- |
| `lua/ballista_data.lua` | every number of Ballista, the rewards and the schedule |
| `lua/ballista_match.lua` | one match from start to end, travel, rewards |
| `lua/ballista_game.lua` | Ballista itself, and what a game has to hold |
| `lua/ballista_bots.lua` | picking bots, how they fight, how they play Ballista |
| `lua/brenner_data.lua` | every number of Brenner, and where its burners stand |
| `lua/brenner_game.lua` | Brenner itself: burners, flames, guards |
| `lua/brenner_bots.lua` | how bots play Brenner |
| `lua/ballista_shop.lua` | what the points buy |
| `lua/ballista_schedule.lua` | matches at set times, and matches that wait for players |
| `lua/ballista_menu.lua` | `!pvp` and the Pursuivants' menu |

The match engine (scheduled matches, petras, quarry, rooks, Gate Breach) is zach2good's Conflict system, built on work
by InoUno and the Eden development team, under the GPLv3: `scripts/globals/conflict` and `src/map/conflict_*`.
