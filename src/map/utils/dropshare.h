// XI: Forever Offline (2026-12-12, Sethy: Ridill 1 in 6 at "Monster item drops" 100x; Hurami: "yes, let's accommodate this")
//
// A drop group is a slot that gives one of several items, picked by weight: Fafnir's Andvaranauts 95 / Ridill 5.
// map.DROP_RATE_MULTIPLIER only raised the chance that the slot gives anything, so in a slot that always gives
// something it could never help the rare item. Now it also reaches inside the slot: every item except the most
// common one (or ones, when several share the highest weight) has its weight times the multiplier.
//   Fafnir at 1x: 95 / 5 (5%). At 2x: 95 / 10 (9.5%). At 10x: 95 / 50 (34%). At 100x: 95 / 500 (84%).
// At 1 nothing changes, and the caller keeps the game's own integer pick there. A slot whose items all weigh the same
// has no rare item and is left as it is. Below 1 the rare items get rarer, as the whole setting does.
// (2026-12-13, SprinklesAK) A "nothing" share (one_of member `nothing`, item 0) is not an item: it keeps its weight, so a
// higher setting never makes the slot give nothing more often. Sewer Syrup's Jelly Ring (95 / nothing 5) fell to 65% at 10x.
// (2026-12-16, Discord Light Windscar: no Neptunal Abjuration: Hands in 12 Byakko kills at 100x) only an item that is really
// rare in its slot is boosted: under RareShare (15 %) of the slot's weight. An abjuration slot is an even-ish split, hands 31 /
// head 23 / legs 23 / feet 23: every piece is wanted. "All but the most common" boosted the three 23s and buried the hands,
// the one piece left out: 31 / 6931 = 0.45 % at 100x instead of 31 %. Now no piece is under 15 % and the slot keeps its
// split. Ridill (5 %) and the Defending Ring (5 %) are boosted as before. When the most common share is "nothing", every
// item is boosted against it whatever its part, also one as common as the "nothing" (item 20 / nothing 80, item 50 /
// nothing 50): boosting an item there only makes the slot give nothing less often. Only the setting's reach inside a slot
// changes: the chance that the slot gives anything at all is still times the setting (mob_entity.cpp DropItems).
// (2026-12-21, Discord Goozmania: no Hunter's Longbow in 13 Juu Duzu kills at 7.5x) an item at exactly 15 % is rare too.
// Juu Duzu's slot is Light Soleas 85 / Hunter's Longbow 15: the bow was not "under" 15 %, so it stayed at 15 % at every
// setting. Now it is boosted (85 / 112.5 at 7.5x, 57 %). The abjurations (23 % and up) still keep their split.
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace dropshare
{
    // An item at or under this part of its slot's weight is a rare item that the setting boosts (2026-12-16; "at" 2026-12-21)
    inline constexpr double RareShare = 0.15;

    // The index of the item that `roll01` (0 <= roll01 < 1) picks, or -1 when there is nothing to pick.
    // `nothing[i]` marks a "nothing" share, which keeps its weight (shorter than `weights`: the rest are items).
    inline auto pick(const std::vector<std::uint16_t>& weights, const double rate, const double roll01, const std::vector<bool>& nothing = {}) -> int
    {
        const auto isNothing = [&nothing](const std::size_t i)
        {
            return i < nothing.size() && nothing[i];
        };

        std::uint16_t most = 0;
        double        slot = 0.0; // the slot's whole weight as written, "nothing" shares included
        for (const auto weight : weights)
        {
            if (weight > most)
            {
                most = weight;
            }

            slot += static_cast<double>(weight);
        }

        if (most == 0)
        {
            return -1;
        }

        bool mostIsNothing = false; // (2026-12-16) the most common share is a "nothing": every item is boosted against it
        for (std::size_t i = 0; i < weights.size(); ++i)
        {
            mostIsNothing = mostIsNothing || (weights[i] == most && isNothing(i));
        }

        const double factor = rate > 0.0 ? rate : 1.0;

        std::vector<double> shares(weights.size(), 0.0);
        double              total = 0.0;
        for (std::size_t i = 0; i < weights.size(); ++i)
        {
            shares[i]          = static_cast<double>(weights[i]);
            const bool rare    = static_cast<double>(weights[i]) <= RareShare * slot + 1e-9; // (0.15 is not exact in a double)
            const bool boosted = !isNothing(i) && (mostIsNothing || (weights[i] != most && rare));
            if (boosted)
            {
                shares[i] *= factor;
            }

            total += shares[i];
        }

        const double target = (roll01 < 0.0 ? 0.0 : roll01) * total;
        double       upTo   = 0.0;
        int          last   = -1;
        for (std::size_t i = 0; i < shares.size(); ++i)
        {
            if (shares[i] <= 0.0)
            {
                continue;
            }

            last = static_cast<int>(i);
            upTo += shares[i];
            if (target < upTo)
            {
                return last;
            }
        }

        return last; // (a roll at the very top after rounding: the last item that can drop)
    }
} // namespace dropshare
