# Besieged in XI Forever Offline

Contributed by Ranyxia for solo and small-group worlds. Off by default: the host turns it on in the launcher under RULES > Content & quests > Besieged. Treasures of Aht Urhgan must be enabled. Turning it off brings the prisoners and the Astral Candescence home.

## Defend Al Zahbi

Earn a mercenary badge and spend time in the Near East. The first Mamool Ja march can begin after two to four real hours. The other two armies prepare independently. The region map shows progress. Once an army sets out, its travel time ranges from 13 to 30 minutes.

Go to Al Zahbi before the army reaches the city. If nobody is there, mercenaries in the region get ten minutes to arrive. If they stay away, the generals fight on their own. An empty region pauses that wait. An attack already in progress can still resolve after the city empties.

At the Whitegate entrance, speak to the Siege Officer near (107, -2, 43.5). Hosts can adjust how many enemies attack and the minimum march level. The choices persist and apply to the next battle. Co-op guests can check the situation. The officer leaves during combat.

- Watch for the gate and wave announcements. Trusts are allowed. Fight the attackers alongside the five generals. A mercenary must contribute damage to earn a battle reward.
- Hold out for an hour or force the surviving attackers to withdraw. If the last general falls, defend the Hall of Binding. The beastmen win if they reach the Candescence.
- Consecutive wins increase the march level. In a world whose level cap is below 99 it stops at level 8: at cap 75 the soldiers are level 66 to 75, captains 77 and an army's leader 78. The optional minimum level and double or triple waves can make a fight much harder.
- A knock-out while you defend the city does not count for a Hardcore character. The recovery battles in the strongholds do count.

## Free prisoners

Captives leave their normal posts and some services close. Find the occupied cell in the captor's stronghold. Trade a Mamook Blackscale Key, Halvung Brass Key or Lamian Bone Key. A main or support Thief can try lockpicking instead. A rescue awards 3,000 Imperial Standing for a general or 1,500 for a merchant. Visit the rescued NPC after one Vana'diel day to collect an unappraised box.

## Recover the Astral Candescence

A loss pauses future attacks. Defeat beastmen in the holding stronghold to collect both temporary key items. They disappear on zoning or login. The first item gets you through the approach and entering the fight spends both.

| Stronghold | First item | Second item | Entrance to battle (X, Z) |
| --- | --- | --- | --- |
| Mamook | Red bell | Blue bell | Mahogany Door (200, 140) |
| Halvung | Musical score, 1st page | Musical score, 2nd page | Decorative Bronze Gate (300, -398) |
| Arrapago Reef | Merrow homunculus | Lamia homunculus | Tidal Gate (-60, -360) |

In Mamook, bring a Tanscale Key. One key lasts for all three upper Ebony Doors with fewer than three human party members in the zone. In solo Lamia Reprisal, Belly Dance drains TP instead of charming the lone player.

Defeat all three guards and touch the Astral Plinth within 30 minutes. Up to six players may enter. A failed attempt preserves enemy progress with a 40 percent HP floor. Recovery awards 1,000 Imperial Standing and restores the Candescence.

## Host testing

Use a disposable world for forced results. These commands change persistent world state and require GM level 1.

- In Al Zahbi, use `!besieged mamook now` to start. Use `halvung` or `arrapago` for the other armies. Use `march` instead of `now` for a timed approach.
- `!besieged` shows the army and prisoner report. `!besieged end` counts as a victory. It is not a neutral cancel.
- `!besieged hard off` and `!besieged swarm off` reset the officer's options.
- `!candescence` reports ownership. With no fight in progress, `!candescence mamook` sets up a recovery and `!candescence alzahbi` gives it back.

## Maintainers

Keep the three entries in modules/init.txt. Their module root also enables the four YAML zone overlays after Phoenix. Import modules/besieged/sql/candescence.sql through normal setup or update before starting the map. Existing clear records survive a repeated module import. Build xi_map and xi_test for the region packet. Regenerate a pre-existing navmeshes/Al_Zahbi.nav from the matching ximesh with off-mesh links disabled.

Run `xi_test --file besieged --keep-going --seed 20261227` on an isolated database. The tests deliberately change event state. Only run one instance. Use the Al Zahbi and three stronghold navigation meshes.

Ranyxia's tuning includes estimates for HP, support, morale, captures, key drop rates and rewards. No retail packet capture established parity. The implementation keeps the city exits open and omits Exemplar Points. Interrupted battles start again at the gate. The contributor reported a shutdown crash during active combat on another build. Finish a fight before stopping a world when possible.
