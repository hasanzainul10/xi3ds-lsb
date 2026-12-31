// g++ -std=c++20 -I src/map tools/tests/test_dropshare.cpp -o /tmp/test_dropshare && /tmp/test_dropshare
// "Monster item drops" inside a drop group (src/map/utils/dropshare.h).
#include "utils/dropshare.h"

#include <cmath>
#include <cstdio>

static int passed = 0, failed = 0;
static void check(bool ok, const char* what)
{
    if (ok) { ++passed; } else { ++failed; std::printf("FAIL: %s\n", what); }
}

// the share of item `index` over an even sweep of rolls
static double share(const std::vector<std::uint16_t>& w, double rate, int index)
{
    const int steps = 200000;
    int       hits  = 0;
    for (int i = 0; i < steps; ++i)
    {
        if (dropshare::pick(w, rate, (i + 0.5) / steps) == index) { ++hits; }
    }
    return static_cast<double>(hits) / steps;
}

static bool near(double a, double b) { return std::fabs(a - b) < 0.002; }

int main()
{
    const std::vector<std::uint16_t> fafnir = { 95, 5 };
    check(near(share(fafnir, 1.0, 1), 0.05), "1x: Ridill 5%");
    check(near(share(fafnir, 2.0, 1), 10.0 / 105.0), "2x: Ridill 9.5%");
    check(near(share(fafnir, 10.0, 1), 50.0 / 145.0), "10x: Ridill 34%");
    check(near(share(fafnir, 100.0, 1), 500.0 / 595.0), "100x: Ridill 84%");
    check(near(share(fafnir, 0.5, 1), 2.5 / 97.5), "0.5x: Ridill rarer");
    check(share(fafnir, 100.0, 0) > 0.15, "the common item still drops at 100x");

    // (2026-12-16, Discord Light Windscar) Byakko's abjuration slot: hands 31 / head 23 / legs 23 / feet 23. No piece is rare in
    // its slot (all over 15 %), so the split stays at every setting. Before, the hands fell to 31 / 6931 = 0.45 % at 100x.
    const std::vector<std::uint16_t> abj = { 31, 23, 23, 23 };
    check(near(share(abj, 1.0, 0), 0.31) && near(share(abj, 1.0, 1), 0.23), "abjurations at 1x: 31 / 23");
    check(near(share(abj, 2.0, 0), 0.31) && near(share(abj, 2.0, 2), 0.23), "abjurations at 2x: the split stays");
    check(near(share(abj, 100.0, 0), 0.31) && near(share(abj, 100.0, 3), 0.23), "abjurations at 100x: hands still 31 %");

    // King Behemoth: Pixie Earring 95 / Defending Ring 5, boosted as Ridill
    const std::vector<std::uint16_t> kb = { 95, 5 };
    check(near(share(kb, 100.0, 1), 500.0 / 595.0), "100x: Defending Ring 84 %");

    const std::vector<std::uint16_t> even = { 500, 500 };
    check(near(share(even, 50.0, 0), 0.5) && near(share(even, 50.0, 1), 0.5), "items of the same weight: nothing changes");

    const std::vector<std::uint16_t> twoTop = { 45, 45, 10 };
    check(near(share(twoTop, 4.0, 2), 40.0 / 130.0) && near(share(twoTop, 4.0, 0), 45.0 / 130.0), "two most common items both keep their weight");

    const std::vector<std::uint16_t> notRare = { 40, 40, 20 }; // 20 % of the slot: not a rare item
    check(near(share(notRare, 4.0, 2), 0.20) && near(share(notRare, 4.0, 0), 0.40), "an item at 20 % of its slot keeps its weight");

    const std::vector<std::uint16_t> mixed = { 70, 20, 10 }; // only the 10 is under 15 %
    check(near(share(mixed, 10.0, 2), 100.0 / 190.0) && near(share(mixed, 10.0, 1), 20.0 / 190.0), "only the item under 15 % is boosted");

    // (2026-12-21, Discord Goozmania) Juu Duzu: Light Soleas 85 / Hunter's Longbow 15. Exactly 15 % is rare too.
    const std::vector<std::uint16_t> edge = { 85, 15 };
    check(near(share(edge, 1.0, 1), 0.15), "Juu Duzu at 1x: Longbow 15 %");
    check(near(share(edge, 7.5, 1), 112.5 / 197.5), "Juu Duzu at 7.5x: Longbow 57 %");
    const std::vector<std::uint16_t> edgeBig = { 850, 150 }; // the same split in per-mille weights
    check(near(share(edgeBig, 10.0, 1), 1500.0 / 2350.0), "an item at exactly 15 % of a 1000 slot is boosted");
    const std::vector<std::uint16_t> justOver = { 84, 16 }; // 16 %: still not rare
    check(near(share(justOver, 10.0, 1), 0.16), "an item at 16 % keeps its weight");
    check(near(share(fafnir, 0.5, 1), 2.5 / 97.5), "below 1 the rare item still gets rarer");

    check(dropshare::pick({}, 2.0, 0.3) == -1 && dropshare::pick({ 0, 0 }, 2.0, 0.3) == -1, "nothing to pick");
    check(dropshare::pick({ 0, 7 }, 3.0, 0.0) == 1 && dropshare::pick({ 7, 0 }, 3.0, 0.999999) == 0, "an item of weight 0 is never picked");
    check(dropshare::pick(fafnir, 100.0, 1.0) == 1 && dropshare::pick(fafnir, 100.0, -1.0) == 0, "rolls at the edges stay inside");
    check(near(share(fafnir, 0.0, 1), 0.05) && near(share(fafnir, -3.0, 1), 0.05), "a rate of 0 or less counts as 1");

    // (2026-12-13) a "nothing" share keeps its weight: a higher setting never makes the slot give nothing more often
    const std::vector<std::uint16_t> syrup = { 95, 5 }; // Sewer Syrup: Jelly Ring 95 / nothing 5
    const std::vector<bool>          syrupNothing = { false, true };
    auto shareWith = [](const std::vector<std::uint16_t>& w, const std::vector<bool>& n, double rate, int index)
    {
        const int steps = 200000;
        int       hits  = 0;
        for (int i = 0; i < steps; ++i)
        {
            if (dropshare::pick(w, rate, (i + 0.5) / steps, n) == index) { ++hits; }
        }
        return static_cast<double>(hits) / steps;
    };
    check(near(shareWith(syrup, syrupNothing, 10.0, 0), 0.95) && near(shareWith(syrup, syrupNothing, 100.0, 0), 0.95), "Jelly Ring stays 95% at 10x and 100x");
    check(near(share(syrup, 10.0, 0), 95.0 / 145.0), "without the mark the 5 is boosted, as before (95 / 50 at 10x)");

    const std::vector<std::uint16_t> mostlyNothing = { 20, 80 }; // a rare item, nothing the rest
    check(near(shareWith(mostlyNothing, { false, true }, 2.0, 0), 40.0 / 120.0), "a nothing share that is the most common: the item is boosted");

    const std::vector<std::uint16_t> threeWay = { 60, 30, 10 }; // two items and nothing; the 30 is not rare (2026-12-16)
    check(near(shareWith(threeWay, { false, false, true }, 2.0, 1), 0.30) && near(shareWith(threeWay, { false, false, true }, 2.0, 2), 0.10),
          "with nothing beside two common items: the split stays, nothing keeps its 10");

    const std::vector<std::uint16_t> rareBeside = { 80, 5, 15 }; // an item, a rare item, nothing
    check(near(shareWith(rareBeside, { false, false, true }, 10.0, 1), 50.0 / 145.0) && near(shareWith(rareBeside, { false, false, true }, 10.0, 2), 15.0 / 145.0),
          "a rare item beside nothing: boosted, nothing keeps its 15");

    const std::vector<std::uint16_t> twoUnderNothing = { 10, 10, 80 }; // two items, nothing the rest
    check(near(shareWith(twoUnderNothing, { false, false, true }, 4.0, 0), 40.0 / 160.0) && near(shareWith(twoUnderNothing, { false, false, true }, 4.0, 2), 80.0 / 160.0),
          "nothing the most common: both items boosted");

    const std::vector<std::uint16_t> tieNothing = { 50, 50 }; // an item as common as nothing
    check(near(shareWith(tieNothing, { false, true }, 3.0, 0), 150.0 / 200.0), "an item as common as nothing is boosted");

    std::printf("%d passed, %d failed\n", passed, failed);
    return failed ? 1 : 0;
}
