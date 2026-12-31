/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

// XI: Forever Offline (alliances, 2026-12-15): the engine's gates on the master switch (SQUAD_ALLIANCES), each with the switch
// off (as release v0.4.28) and on. The switch itself is read once and kept (squad_alliance_on.h SwitchedOn); a test sets it
// with SetSwitchForTest and clears it with ForgetSwitch, so the Lua suite after these cases reads Lua again.

#include "map/ai/helpers/squad_alliance_on.h"
#include "map/ai/helpers/squad_fallen_target.h"
#include "modules/custom/cpp/bot_navigation.h"

#include <catch2/catch_test_macros.hpp>
#include <vector>

using namespace squad::alliance;

namespace
{

struct TestGroup
{
    std::vector<int> predicates;
};

} // namespace

TEST_CASE("alliance switch: the kept answer can be set and cleared by a test", "[squad][alliance][switch]")
{
    SetSwitchForTest(true);
    CHECK(SwitchedOn());
    SetSwitchForTest(false);
    CHECK_FALSE(SwitchedOn());
    ForgetSwitch();
    CHECK_FALSE(SwitchState().has_value());
}

TEST_CASE("alliance switch: a rule with an alliance target or condition is refused when off", "[squad][alliance][switch]")
{
    // off: MAIN_TANK (40), OFF_TANK (41), and the conditions 150-161 are refused; release targets and conditions are not
    CHECK(RuleRefused(40, {}, false));
    CHECK(RuleRefused(41, { 1 }, false));
    CHECK(RuleRefused(0, { 3, 150 }, false));
    CHECK(RuleRefused(0, { 161 }, false));
    CHECK_FALSE(RuleRefused(0, { 1, 9, 90 }, false));
    CHECK_FALSE(RuleRefused(17, { 91 }, false));
    // (2026-12-16) a condition about a subject: its base id decides. READYING_MS_AOE (159) of the ENEMY is refused; an
    // ordinary condition (HPP_LT 3) of SELF passes
    CHECK(RuleRefused(0, { static_cast<uint16_t>(159 + 0x2000) }, false));
    CHECK(RuleRefused(0, { squad::condsubject::Encode(155, squad::condsubject::Subject::Self) }, false));
    CHECK_FALSE(RuleRefused(0, { static_cast<uint16_t>(3 + 0x1000) }, false));
    CHECK_FALSE(RuleRefused(0, { static_cast<uint16_t>(159 + 0x2000) }, true));
    // on: nothing is refused here
    CHECK_FALSE(RuleRefused(40, { 150, 161 }, true));
}

TEST_CASE("alliance switch: only groups the marks emptied are dropped", "[squad][alliance][switch]")
{
    // a group that came empty stays (the release: the rule never fires); a group of marks alone goes; others stay
    std::vector<TestGroup> groups{ TestGroup{}, TestGroup{}, TestGroup{ { 1 } } };
    DropEmptiedGroups(groups, { false, true, true });
    REQUIRE(groups.size() == 2);
    CHECK(groups[0].predicates.empty());
    CHECK(groups[1].predicates.size() == 1);
}

TEST_CASE("alliance switch: a grouped bot and an invite", "[squad][alliance][switch]")
{
    // off: the release, it leaves its party for every invite
    CHECK(BotLeavesForInvite(true, true, false));
    CHECK(BotLeavesForInvite(true, false, false));
    // on: an alliance invite is for the party's leader, delivered by the standard handler
    CHECK(BotLeavesForInvite(true, true, true));
    CHECK_FALSE(BotLeavesForInvite(true, false, true));
    // not grouped: nothing to leave
    CHECK_FALSE(BotLeavesForInvite(false, true, false));
}

TEST_CASE("alliance switch: the following line and its rows", "[squad][alliance][switch]")
{
    // off: always the release's line of 12 places, never rows
    CHECK(botnav::FollowLineSlots(false) == 12);
    CHECK_FALSE(botnav::FollowInRows(17, true, false));
    // on: 18 places, and rows for more than six followers while the leader stands still
    CHECK(botnav::FollowLineSlots(true) == 18);
    CHECK(botnav::FollowInRows(7, true, true));
    CHECK_FALSE(botnav::FollowInRows(6, true, true));
    CHECK_FALSE(botnav::FollowInRows(17, false, true));
}

TEST_CASE("alliance switch: a fallen member getting up after its Raise", "[squad][alliance][switch]")
{
    squad::fallen::Facts facts;
    facts.dead      = true;
    facts.sameZone  = true;
    facts.raisable  = true;
    facts.distance  = 5.0f;
    facts.castReach = 20.0f;
    // off (gettingUp is never set): picked, as in the release
    CHECK(squad::fallen::Judge(facts) == squad::fallen::Pick::InReach);
    // on, with its HP back: passed over (no second Raise on a member that took the first)
    facts.gettingUp = true;
    CHECK(squad::fallen::Judge(facts) == squad::fallen::Pick::No);
}
