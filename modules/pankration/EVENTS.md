# The Pit's events (Pankration notes)

Which event each Colosseum NPC opens, what its menu sends back and which parameters it expects. Retail captures of
these scenes were not available when this was written (December 2026), so most rows are still open. Fill a row in
from the game itself, as below, and the NPC's chat lines can then give way to its retail scene.

## Known

| NPC | Event | Parameters | Answers | Source |
| --- | --- | --- | --- | --- |
| Gate: The Pit (Whitegate `_1e9`) | 133 | none | option 1 enters The Colosseum | core script `scripts/zones/Aht_Urhgan_Whitegate/npcs/_1e9.lua` |
| Gate: The Pit (Colosseum `_1e9`) | 51 | none | leaves for Whitegate | core script |
| Zandjarl | 1900 | p0 = jettons held | shop option, see below | core script (its option map is marked TODO) |

Zandjarl's 1900 options as the core script reads them (not checked against retail): 1 Soultrapper (2 jettons),
257 Soultrapper 2000 (500), 513 Zoraal Ja's Helm (5000), 65537 Blank Soul Plates x12 (2), 65793 High-Speed Soul
Plates x12 (500), 66049 Dartorgor's Coif, 131585 Lamia No.3's Garland, 197121 Cacaroon's Hood (5000 each).

## Open

| NPC (per cage: Annihilation, Bloodlust, Carnage, Diablo) | Role | Event | Now |
| --- | --- | --- | --- |
| Abhrem, Idjham, Biwhal, Whashai | Soul Reflector Manager: soul plate and ice crystal into a reflector | ? | chat lines, `lua/pankration_reflectors.lua` |
| Kadjayhal, Ghalizham, Wharoub, Zhashdi | official soul screener: reflector into an official one | ? | chat lines |
| Bebo Jhatabia, Masya Rhaliduva, Saco Alyahka, Vyki Parabuji | reflector forger (a guess: no source names the forgers) | ? | chat lines, `!pitname` |
| Kaheema | Battlecage Registrar, Annihilation | ? | chat lines: trade the official reflector to sign up, talk to confirm (phase 2) |
| Rayeewa, Tadeewa, Salyadh | Battlecage Registrar | ? | silent |
| Kanawawa | cage teleporter, Annihilation | ? | chat lines: starts the match (phase 2) |
| Kumumu, Nalpupu, Niwawa | cage teleporter | ? | silent |
| Speaking Tubes (8, two per command platform) | the 9 orders during a match | ? | a two-step menu (phase 3), `lua/pankration_orders.lua` |

## How to map an event in game

1. In The Colosseum: `!pitevent <event id> [p0,p1,...]`, for example `!pitevent 1000` or `!pitevent 1000 0,1`.
2. Talk to a manager, screener, forger, registrar, cage teleporter or speaking tube. The event plays instead of the chat line.
3. Each menu choice prints `[Pit probe] Event N update: option X` or `finish: option X`. Note the scene, its
   choices and the options here. `!pitevent off` cancels a probe you didn't use.

Event IDs near Zandjarl's 1900 are the first place to look. A wrong ID can show nothing or a scene from elsewhere in
the zone; that does no harm.

The game's own lines for these NPCs: `python dev/client/dump_zone_dialog.py 71` in the kit folder writes
`dialog_zone71.txt`, one line per text ID (read only). Those IDs go in `scripts/zones/The_Colosseum/IDs.lua`.
