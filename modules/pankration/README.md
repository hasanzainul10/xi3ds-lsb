# Pankration (XI: Forever Offline)

Pankration in The Colosseum, built in phases from the Pankration build plan (Dec 2026). Retail added it in the
September 11, 2007 update, so it is in this server's era. On by default.

## Phase 0: the Pit is open

- `lua/pankration_door.lua`: Gate: The Pit in Aht Urhgan Whitegate works again.
  Phoenix hides it because Phoenix does not run Pankration; this module loads after Phoenix and undoes that.
- `lua/pankration_zandjarl.lua`: Zandjarl trades Imperial coins for jettons at retail's rates (1 a bronze piece,
  10 a silver, 30 a mythril, 200 a gold), and, not retail, buys jettons back at half that rate with
  `!coins bronze|silver|mythril|gold [count]` said by him (2, 20, 60 or 400 jettons a coin, 1 to 99 coins at a time).

## Phase 1: from a soul plate to an official reflector

- `lua/pankration_reflectors.lua`, in The Colosseum, one of each per cage:
  - Soul Reflector Managers (Abhrem, Idjham, Biwhal, Whashai): trade a soul plate and an ice crystal, get a Soul
    Reflector. Refused if the plate's family is on the prohibited list (`xi.pankration.prohibitedFamilies`). The
    reflector gets the plate's monster, a random English first and last name, a random temperament and
    aggressiveness, discipline 0, a starting level of the plate's level / 10 (at least 1), and the plate's feral
    skill as its innate skill (slot 6), at that level.
  - Official soul screeners (Kadjayhal, Ghalizham, Wharoub, Zhashdi): trade a Soul Reflector, get an Official Soul
    Reflector with the same monster. You can hold one official reflector (it's a rare item).
  - Forgers (Bebo Jhatabia, Masya Rhaliduva, Saco Alyahka, Vyki Parabuji; a guess): trade an Official Soul Reflector
    to read your monster's data (you keep it). `!pitname <first> <last>` by a forger renames it; `!pitname list`
    shows the 32 English first and last names.
  - Their retail scenes and menus aren't decoded yet, so they speak in chat lines. `!pitevent` maps events in game:
    see `EVENTS.md`.

## Phase 2: the first match

- `lua/pankration_match.lua`, the Annihilation cage:
  - Kaheema signs you up: trade her your Official Soul Reflector (you keep it).
  - Kanawawa sends you to the command platform and the match starts: your monster against a computer monster
    (retail's stand-in when nobody was waiting) with a random name and temperament, within 3 levels of yours. Two of
    The Colosseum's Pit_Monster slots take the two monsters' looks, moves and levels and are set on opposite sides.
  - Three minutes. 0 HP loses at once; at the gong the one with more HP left (in percent) wins, and equal is a draw.
    You're sent back out by Kanawawa.
  - Talk to Kaheema within 3 days to confirm: your monster gets the experience and you get the same number of
    jettons, from retail's table (200/100 against a monster 8 or more levels above yours, down to 5/5 against one 8
    or more below; a draw pays half the win). Level 50 is the top.
- `lua/pankration_data.lua`: the table above, the round's length, how much experience a level takes (not retail:
  100 + 3 x level, about 86 even wins from 1 to 50), and where the cage, the platform and the way out are. Those
  positions are a guess: change them here if the monsters or you land in the wrong place (`!pos` shows where you
  stand).
- `lua/pankration_pools.lua`: each monster's look, size and moves, copied from `data/zones/*/mobs.yaml` by
  `tools/make_pool_data.py` (run it again after changing a monster pool there), and the computer's monster list.
- Not yet: the other three cages, Diablo's bigger pay, retail's scenes.

## Phase 3: orders and temperament

- `lua/pankration_orders.lua`:
  - During your match, talk to a speaking tube on the command platform: a menu of the four leans (tame, wild,
    defensive, aggressive), each with its two retail orders, and "You're on your own!". One order every 10 seconds.
  - Discipline decides whether the monster obeys: 25% at the lowest, rising to 95% at the highest. An ignored order
    changes nothing.
  - An obeyed order pushes how the monster fights for the rest of the match (the latest order on a lean replaces the
    last one; "You're on your own!" drops them). Both monsters fight by their temperament and aggressiveness:
    - Wild uses TP moves early (at 1000 TP fully wild), tame saves them (3000 fully tame) and, with 1000 TP or more,
      answers the opponent's spell or TP move with its own. Below 25% HP any monster uses a ready move.
    - Aggressive gets up to 15% more attack and 15% less defense; defensive the other way round.
  - What the match taught goes on the official reflector at the gong if you gave any order: discipline +4 (a rank
    every 4 such matches), and temperament and aggressiveness move a point per strong order obeyed and half a point
    per mild one, at most 2 points (a rank) each per match.
  - Pit service by Zandjarl: `!pitreset temperament` puts temperament and aggressiveness back to the middle,
    `!pitreset discipline` puts discipline back to the lowest; 500 jettons either way.
  - Not retail (unpublished), so ours: which order of a pair is the strong one, the obey chance, the training per
    order, the TP and stance effects, the 10 seconds, the price. All are values at the top of the file.
  - Not yet: retail's order scene (the tubes use a menu), a tame monster picking a stun or a defensive move to
    answer with (it uses whatever move it would have used).

## Phase 4: feral skills

- `lua/pankration_skills.lua`:
  - Teaching (retail): trade a soul plate and your official reflector to an official soul screener (Kadjayhal or
    any cage's screener). For 1 jetton your monster learns the plate's skill in the first free slot, and the plate is
    used up. Refused, with the reason, during a match, for a skill it already knows, with no free slot, or past its
    feral points.
  - Feral points: each skill costs its retail amount (5 to 70). Your monster holds 40 plus 2 per level (42 at level
    1, 140 at 50); the innate skill costs nothing. Not retail (unpublished), so ours, and the same for every family.
  - Skills work in your matches: stat, attack, defense, magic and resistance skills add mods, instant skills are up
    for the whole round, and added effect skills (poison, paralysis, drain, fire damage and so on) land on your
    monster's hits. All come off at the gong.
  - Leveling (retail): a skill that levels gains one a match, up to 50. Skills with a number in the name (STR +25),
    job, resist, scroll, dice and tool skills don't level. A skill works at half strength at level 0 and full at 50
    (ours). A taught skill starts at the plate's level (the captured monster's level / 10).
  - `!pitskills` lists your monster's skills, feral points and slots. `!pitskills remove <slot>`, by a screener and
    outside a match, removes one after a yes. The innate skill stays.
  - Pit service: `!pitslot`, by Zandjarl, buys the extra slot (slot 7) for 5,000 jettons, once, for every monster you
    raise (not retail: ours).
  - Not retail (unpublished), so ours: the feral point formula, every effect's size, the 50% to 100% scaling, the
    extra slot's price. Dia and Bio attacks lower defense and attack. All are values at the top of the file.
  - Not yet: job, scroll, dice and tool skills (they can be taught and listed, and say they do nothing yet), skills
    on the computer's monster.

Nothing in the core scripts changes for feral skills, and no C++ or SQL: a server restart is enough. The Pit's NPCs
(the speaking tubes too) have no core script, so the module makes the tables the map server reads for them.

## Phase 4: skill rings

- `lua/pankration_rings.lua`: Zandjarl sells 11 skill rings in `!pitshop` (Skill rings), 10,000 jettons each, one of
  each, once you have 30 Pit wins. Each gives +50% skill-up chance in its area while worn:
  - Woodworking, Smithing, Goldsmithing, Clothcraft, Leathercraft, Bonecraft, Alchemy and Cooking Pit Rings, and the
    Fishing Pit Ring: new mods `WOODWORKING_SKILLUP_RATE`..`COOKING_SKILLUP_RATE` (1223-1230) and
    `FISHING_SKILLUP_RATE` (1231) in `data/enums/mod.yaml`, read in `src/map/utils/synthutils.cpp` and
    `fishingutils.cpp`, and in Craftzilla's skill-up rolls (`craftzilla_rules.lua`).
  - Magic Pit Ring: `MAGIC_SKILLUP_RATE` (65). Combat Pit Ring: `COMBAT_SKILLUP_RATE` (64), which covers weapons,
    archery, guard, evasion, shield and parry. Both are retail mods the game already reads.
- Wins: a win counts when you confirm it at a registration officer (`pankration_match.lua`, `[Pankration]Wins`),
  from this phase on; earlier wins aren't counted. The confirmation says how many you have.
- `sql/pankration_rings.sql`: the items, 23876-23886, level 1 rings for every job, Rare and Ex like the guild rings.
  dbtool imports it (the launcher's PLAY does this when the server checkout changes). Their names, descriptions and
  icons in the game files come from the kit's `pankration_rings.py`, which the launcher applies.
- Not retail: the rings, their names and numbers, the price and the 30-win rule are ours (the build plan).
- Needs a server rebuild (`Rebuild server.bat`) for the new mods and the C++ change.

Tests: `luajit modules/custom/tests/test_pankration.lua <server root>`,
`luajit modules/custom/tests/test_pankration_reflectors.lua <server root>`,
`luajit modules/custom/tests/test_pankration_match.lua <server root>`,
`luajit modules/custom/tests/test_pankration_orders.lua <server root>`,
`luajit modules/custom/tests/test_pankration_shop.lua <server root>`,
`luajit modules/custom/tests/test_pankration_skills.lua <server root>`,
`luajit modules/custom/tests/test_pankration_rings.lua <server root>`,
`luajit modules/custom/tests/test_pankration_bots.lua <server root>`,
`luajit modules/custom/tests/test_pankration_exhibition.lua <server root>` and
`luajit modules/custom/tests/test_pankration_exp_rings.lua <server root>`.

## Phase 5, part 1: bot trainers in the Pit

- `lua/pankration_bots.lua`: bots catch monsters while they hunt and fight yours in the Pit.
  - Catching: a bot with no monster has a 3% chance to catch each monster it defeats, if the family isn't prohibited
    and its look is known. Its level, name and innate skill follow your rules (a level 37 monster makes a level 3 Pit
    monster). Its temperament and aggressiveness lean with the bot's style (hunters wild and aggressive, crafters
    tame, gatherers defensive, merchants both). The server news hears about it. A listener on each online bot,
    set up from `xi.bots.onTick` every 5 seconds, sees its kills.
  - Matches: when a bot's monster is within 3 levels of yours, a bot trainer takes the other side, picked at random
    among them; otherwise the computer's monster, as before. The start line names the trainer. Its monster brings its
    feral skills, added effects included (`pankration_skills.lua` now puts skills on both sides).
  - Orders: every 10 seconds the bot may shout an order through its tube, as often as its style likes (hunters
    most, merchants least). It holds back when its monster is under 25% HP, presses when yours is, and otherwise
    leans its style's way; sometimes it says "You're on your own!". Its monster obeys as often as its discipline
    allows, as yours does.
  - Growth: after the match the bot's monster gains experience by the same table as yours (a win, loss or draw from
    its side), its skills gain a level, its discipline rises if the bot gave orders, and each new level has a 50%
    chance to teach it a feral skill that fits its feral points and does something in the Pit, up to 4 skills. Its
    wins and losses are kept, and when the bot is online, its wins against you are server news.
  - Kept in the bot's character variables (`[PitBot]Monster`, `Name`, `Exp`, `Record`, `Skill1`-`Skill4`).
- `!pitbots` lists the bot trainers and their monsters, highest level first. `!pitbots catch <bot>` gives that bot a
  monster at your monster's level now, to test with, instead of waiting for a catch.
- Not retail: bots don't use a Soultrapper, plates or the Pit's NPCs, and they fight you whether or not they are
  online. Bots fighting each other came in part 2; the other cages, the ladders and bots visiting the Pit in part 3
  (below); the tournament is part 4.
- No rebuild needed: Lua only.

## Phase 5, part 2: exhibition matches between bot trainers

- `lua/pankration_exhibition.lua`: while a player (not a bot) is in The Colosseum, the Bloodlust and Carnage cages
  each run matches between two bot trainers whose monsters are within 3 levels of each other.
  - A cage starts its next match a minute after its last one ended, with two bots picked at random among those whose
    monsters aren't in another match (yours or an exhibition). With no pair, it looks again 10 seconds later.
  - The match runs like yours: three minutes, temperament, feral skills, and both bots shouting orders in their own
    style. Afterwards both monsters grow as in part 1, and the winner's bot tells the server news.
  - Everyone in The Colosseum hears a match start and end, and a monster's new level. Within 30 yalms of a cage you
    hear its bots' orders. A match that ran past the gong while nobody was there to run its timers is ended at the
    next tick.
- `!pitwatch` lists the exhibition cages, the monsters' HP and the time to the gong. `!pitwatch bloodlust` or
  `!pitwatch carnage` takes you to that cage's platform (in The Colosseum, outside your own match).
- `pankration_data.lua` has the two cages (`xi.pankration.exhibitionCages`). Which cage is Bloodlust and which is
  Carnage is a guess (south-west and north-east of the Pit); moving one is one entry.
- `pankration_bots.lua` now keeps a bot per side (`match.bots.ally`, `match.bots.foe`) and marks a bot busy while
  its monster is in a match, so it can't be in two at once. `pankration_match.lua` shares its slot, monster and
  result helpers with the exhibitions.
- Not retail: no registrars, jettons or bets for exhibitions, and the bots don't need to be in the Pit (bots that
  visit it, part 3, go first).
- No rebuild needed: Lua only.

## Phase 5, part 3: the four cages, the Pit ladders, the Diablo title and bots visiting (Dec 12)

- `pankration_data.lua` now has all four cages (`xi.pankration.cages`): Annihilation (north-west), Bloodlust
  (south-west), Carnage (north-east) and Diablo (south-east), each with its registrar and official. Kaheema and
  Kanawawa serve Annihilation as before; Rayeewa and Kumumu, Tadeewa and Nalpupu, Salyadh and Niwawa are the other
  three in that order, a guess (`EVENTS.md` lists them in no order). Diablo's platform and cage are a guess too:
  moving one is one entry. Every cage sends you back to Annihilation's exit.
  - `[Pankration]Booked` now keeps the booked cage's number. Any registrar takes your official reflector for a free
    match in their cage, and its official starts it. An exhibition match never starts in a cage that's in use, and
    you can't start a match in a cage that's running one.
- `lua/pankration_ladder.lua`: the Pit ladders, one per cage, all filled with bot trainers (each bot gets a ladder
  monster of its own, kept apart from the one it catches):

  | Ladder | Cage | Levels | Ranks | Feral skills | Discipline | Bot orders |
  | --- | --- | --- | --- | --- | --- | --- |
  | Novice | Annihilation | 1-15 | 10 | 1-2 | 0-20 | rare, mostly "You're on your own!" |
  | Veteran | Bloodlust | 15-30 | 15 | 3 | 30-60 | often |
  | Master | Carnage | 30-45 | 20 | 5 | 60-100 | most of the time, answering yours |
  | Champion | Diablo | 45-50 | 10 | 5, built as a tank or a striker | 100-127 | nearly always, answering yours |

  - A rank's monster fights at the ladder's top level at rank 1 and its bottom level at the last rank.
  - Join at the cage's registrar with your official reflector's monster within the ladder's levels. Novice is open
    to all; Veteran needs a top 3 Novice rank or 10 Pit wins; Master a top 3 Veteran rank; Champion a top 3 Master
    rank. You start below the last rank, and you're on one ladder at a time.
  - The registrar's menu books a challenge up to 2 ranks above you; the official starts it. A win swaps your places,
    a loss keeps the ranks, and you wait one match before challenging the same trainer again. A monster above the
    ladder's top level can't climb above rank 3 there.
  - Rewards: jettons the first time you reach each rank (25, 50, 100, 200 by ladder); gil the first time at rank 1
    (5,000, 15,000, 40,000, 75,000); each week ranks 1-3 get gil (Novice 1,000/500/250, Veteran 3,000/1,500/750,
    Master 8,000/4,000/2,000, Champion 20,000/10,000/5,000) and jettons (300/200/100, 600/400/200,
    1,200/800/400, 2,400/1,600/800). Weekly pay is on Monday 00:00 UTC; offline, it waits until you next look.
  - The Diablo title: Champion rank 1 can challenge the champion at Salyadh. Win and you hold the title, which pays
    25,000 gil and 3,000 jettons a week until Champion rank 1 takes it from you.
  - While you're away: every 10 minutes a bot on each ladder challenges the trainer above it, played out on the
    monsters' strength, and missed steps are caught up (a day's worth at most) while you play: one ladder a second, so
    a day away takes about 15 minutes and never holds up the server. A bot may challenge you from the rank
    just below: your monster defends as strong as when you last booked, and you drop at most one rank (or lose the
    title) a day this way. The registrar and `!pitladder` say what changed since you last looked.
  - `!pitladder` lists each ladder's top 3, your rank and the champion; `!pitladder novice` (or veteran, master,
    champion) shows a ladder's top 5.
  - Bot visits: every 5 minutes an online bot with a Pit monster, idle alone in town, goes to The Colosseum and
    stands by a command platform; the bots' own life sends it home after 2 to 5 minutes. At most 6 visit at once.
    Exhibitions pick visiting bots first.
  - Kept in server variables (`[PitLadder]...`) and character variables (`[PitLadder<n>]...` on bots,
    `[Pankration]Ladder...` on you).
- Not yet: the bots don't sign up through the Pit's NPCs; ladder titles and the Mog House trophy (they need client
  text); rotating weekly ladders, the weekly tournament and co-op fights are part 4.
- No rebuild needed: Lua only.

## Phase 5, part 4: the special ladder, the weekly tournament, co-op matches, titles and the trophy (Dec 12)

- Every registrar now opens on its cage's menu: the cage's ladder (part 3's menu), this week's special ladder, the
  weekly tournament, and "Challenge someone here". Pay, titles or a trophy that waited for you come first, then any
  live match you've been asked to.
- `lua/pankration_special.lua`: one more ladder that every registrar books, in their own cage. It starts over each
  Monday 00:00 UTC with a new rule, in turn: a family week (only one family may fight: Beasts, then Vermin,
  Plantoids, Birds, Lizards, Amorphs, Aquans, Undead, Arcana, Demons, Dragons), bare hands (only the innate feral
  skill fights), silent trainers (no orders on either side), upset week (every opponent 5 levels above your monster,
  which may be at most level 45) and fresh catch (only a monster made official this week).
  - 10 ranks of bot trainers, the same bots as the four ladders (only a few bots are left over), each with a monster
    for the week's rules. An opponent's level follows yours: 3 above at rank 1 down to 2 below at rank 10.
  - Join and challenge as on the other ladders. Each week ranks 1-3 get 1,500/750/375 gil and 300/200/100 jettons,
    then everyone starts over. No first-time rewards.
  - `lua/pankration_pool_groups.lua` (made by `tools/make_pool_data.py` with `pankration_pools.lua`) lists each
    family's monster pools.
- `lua/pankration_tournament.lua`: the weekly tournament, 16 trainers.
  - Sign up at any registrar during the week for the next one: 100 jettons, a monster of level 30 or more. Withdraw
    for your jettons back.
  - After the Monday reset the bracket is drawn: the Diablo champion first, then the sign-ups, then the Champion and
    Master ladders' bots. It only runs when someone signed up. One match a minute while someone is online.
  - Your match: if you're in The Colosseum and free, it's booked in the Diablo cage and Niwawa starts it, with your
    orders (10 minutes to start it). Otherwise your monster fights on its own, as it was when you last came to a
    registrar, and the stronger monster is likelier to win. Bot against bot and player against player are played out
    the same way, and everyone in The Colosseum hears each result.
  - Prizes for players: 100/200/300/500 jettons for each win by round; the winner gets 100,000 gil, a Mythril Trophy
    (the retail Mog House furnishing, rare) and the title Ultimate Champion of the World; the runner-up 50,000 gil;
    the other two semi-finalists 25,000 gil. Offline, it waits until you next talk to a registrar.
  - `!pitladder special` shows the special ladder's standings and this week's rule.
  - `!pittourney` shows the bracket. A GM can start one now with `!pittourney start`, from whoever signed up.
- `lua/pankration_coop.lua`: co-op matches, two trainers in one cage, each giving orders to their own monster from
  the same command platform.
  - A ladder challenge (any ladder, or the Diablo title) against a player who's in The Colosseum and free asks them
    to fight it out live: they have 2 minutes to answer at any registrar. If they accept, the match starts at once.
    If they turn it down or don't answer, the challenger's next try fights their monster as it defends on its own.
  - "Challenge someone here" asks another trainer here to a friendly match: no ranks, the usual experience and
    jettons for both. Both results are confirmed with the registrar as usual.
- Titles (retail ones, so no client change): Novice rank 1 Animal Trainer, Veteran rank 1 Master Tamer, Master rank 1
  Master Brawler, the Diablo title Champion of Aht Urhgan, a tournament win Ultimate Champion of the World.
- Not retail: retail had no special ladders, tournament or matches between players. Not yet: two players who meet in
  the tournament don't fight live, and bot against bot isn't shown in a cage.
- No rebuild needed: Lua only.

## Phase 5, part 5: bots sign up at the registrars (Dec 13)

- `lua/pankration_visits.lua`: a bot that visits the Pit (every 5 minutes, as in part 3) now goes to a cage's
  registrar, bows, says what it wants in /say, and signs up through the same functions your menu choices use. Everyone
  in The Colosseum is told what it signed or booked. Its business is the first of these that fits:
  - The weekly tournament: a Champion or Master ladder bot with a monster of level 30 or more signs up for next week.
    Bots take at most 8 of the 16 seats this way, so players always find room, and pay no fee.
  - A ladder challenge: a ladder bot books a trainer up to 2 ranks above it at its ladder's registrar, walks to the
    command platform, and the result is told 20 seconds later. Same rules as the ladder's other challenges: a player
    defends only from directly above and at most once a day, and a bot never challenges a player who is in The
    Colosseum.
  - The queue: a bot with a Pit monster signs up for a match and waits by that cage's command platform for 4 minutes.
    When you sign up for a match, a waiting bot whose monster is near your monster's level takes the other side first,
    before any other bot trainer or the computer's monster.
- Bots still can't open a menu, so, as with `bots_bcnm.lua`, the bot walks up to the NPC and the exchange is made for
  it. Not retail: bots pay no fees. A visit or a place in the queue is lost if the server restarts. Part 6 (below)
  fights a bot's ladder challenge in a cage while someone watches.
- No rebuild needed: Lua only.

## Phase 5, part 6: bot matches in the cages, and co-op in the Hub and friends' worlds (Dec 13)

Hurami asked: "can we have co op fights in the hub (or in peoples worlds or co op games) and can bot vs bot matches be
shown in the cage?"

- Bouts (`lua/pankration_exhibition.lua`): a match between trainers who aren't here to give orders themselves is
  fought in a cage while a player is in The Colosseum to see it, and played out on the two monsters' strength
  otherwise, as before:
  - A visiting bot's ladder challenge (`lua/pankration_visits.lua`), in its ladder's cage first, then any free cage.
    Both monsters fight at the target rank's level, as when it's played out; the ranks change at the gong.
  - A weekly tournament match that no player here is offered (bot against bot, or a player's monster defending on its
    own), in the Diablo cage first. The tournament waits for the gong, and the next match comes a minute later. A
    draw at the gong goes to the stronger monster's side, as when played out.
  - A player's monster that defends fights on its own, as it was when they last came to a registrar, and nothing
    else can challenge it meanwhile. Bots give orders as their ladder's trainers do.
  - A cage that a player here has booked for their own match isn't used. Everyone in The Colosseum hears the start
    and the result; `!pitwatch` lists these cages too and takes you to them.
  - `xi.pankration.BOUTS_LIVE = false` plays them all out, as before part 6.
- Co-op in the Hub and in a friend's world: co-op matches (part 4) need both trainers in The Colosseum of the same
  world, which is what visiting gives you: on The Hub, or in a friend's world you visit by code, the Pit is that
  world's, with its own ladders, tournament and exhibitions. It's there once that world's server has this module.
  - What travels with your character: your reflectors and their monsters, jettons, your Pit wins, and a result you
    haven't confirmed yet (confirm it at any registrar).
  - What stays in each world: your ladder places, best ranks, the special ladder, a booked match, pay and titles a
    world's ladder owes you, and your monster's defending snapshot (the kit's `launcher_passport.py` keeps
    `[Pankration]Booked`, `Challenge...`, `Ladder...`, `Owed...`, `Special...` and `[PitMine]...` home, as it does
    with bot settings). Before this, they would have travelled and come back over what your home world wrote while
    you were away.
  - A friend's world removes a visitor's character when they go home, so a ladder place there ends with the visit;
    The Hub keeps it for your next visit. The ladders are now checked every hour as well as at start, so a trainer
    whose character is gone drops off and a bot takes the rank.
- No rebuild needed: Lua only. The kit change is in `launcher_passport.py` (a launcher restart).

## Zandjarl's own wares (the plan's phase 2 prizes)

- `lua/pankration_shop.lua`: `!pitshop`, said while standing by Zandjarl, opens a menu (his retail shop scene still
  sells retail's 8 items):
  - Pankration's own experience rings and their recharges (below, `lua/pankration_exp_rings.lua`). Until
    Dec 12 he sold the three experience bands instead; the Conquest Overseers still sell those.
  - Costume belts that turn you into a monster for an hour: Mandragora, Goblin, Quadav and Worm, 500 jettons each
    (not retail: our price). The items and their effects are the core's own. The Quadav Belt isn't rare; the others
    are one per person.
  - The Kupo Shield (the retail shield, rare and ex), the Pit's top prize: 100,000 jettons (Hurami's price, Dec 12).
    It sits with the belts under "Prizes", since a menu holds at most 5 options.
  - Each purchase asks for a yes first.

## Experience rings (Dec 12)

- `lua/pankration_exp_rings.lua` and `sql/pankration_exp_rings.sql`: four rings of Pankration's own, items
  23887-23890, sold and recharged by Zandjarl from `!pitshop`:

  | Ring | Bonus | Lasts | Most bonus exp | Charges | Between uses | Jettons | Recharge |
  | --- | --- | --- | --- | --- | --- | --- | --- |
  | Brawler's Ring | +25% | 120 min | 750 | 10 | 15 min | 1,750 | 875 |
  | Gladiator's Ring | +50% | 180 min | 1,500 | 5 | 1 hour | 2,250 | 1,125 |
  | Champion's Ring | +75% | 180 min | 3,000 | 3 | 8 hours | 3,000 | 1,500 |
  | Pankrator's Ring | +100% | 240 min | 5,000 | 2 | 16 hours | 4,000 (after 30 Pit wins) | 2,000 |

  - You can hold any two different rings at a time. Their bonuses don't add up: like the bands, a ring can't be used
    while an experience bonus is on.
  - Recharging costs half the ring's price, any time, for a ring in your inventory (not worn): Zandjarl swaps it for
    a fully charged one.
  - Charges and the wait between uses are the game's own (`item_usable`), so the game window shows them. The game
    files (names, descriptions, icons, charges, waits) come from the kit's `pankration_exp_rings.py`, run by the
    launcher at PLAY.
- Not retail: retail's Zandjarl sold no experience rings. These are ours.

## Switch

On by default. The launcher's switch (Rules, Expansions, "Pankration") puts `#` before the `pankration` line in
`modules/init.txt` when you turn it off, and takes it away again when you turn it on. By hand: the same edit, then
restart the server. With it off, the Pit door is closed again, as Phoenix has it, and the Pit's NPCs are silent.
