"""Bot-only parties: the community Gambit Library (an HTML page of import codes) -> bots_gambit_library_data.lua.

(2026-12-15) Bots in a party with no real player run these profiles instead of the Stock sets
(bots_gambit_library.lua chooses one by job, support job and level). When the author publishes a new revision:

    python -I gen_bots_gambit_library.py <library.html> <kit>/addons-src/Gambits <server root> [--check]

Every import code goes through the Gambits editor's own reader (squad_editor.lua parse_import: format, check number,
every rule) and the server's own rule decoder (gambits_squad.lua G.decodeRule), as make_squad_default_sets.lua does for
the Stock sets. What the running map server supports is checked in the game, rule by rule (squad_rulesets.lua
R.ruleProblems, as for the Stock sets): a row it cannot run is left out there, never the whole profile. A code that fails keeps the profile's previous version (when there is one) and the report says why: a bad
code never replaces a good one. The report lists every difference from the previous file. --check: report only, nothing
written.
"""

import html
import os
import re
import sys

import lupa.luajit21 as lupa  # pylint: disable=import-error

OUT_REL = "modules/custom/lua/bots_gambit_library_data.lua"


def read_cards(path):
    text = open(path, encoding="utf-8").read()
    rev = re.search(r"Gambit Library\s*(?:&mdash;|—|-)\s*(Rev[\w.]+)", text)
    cards = []
    for m in re.finditer(r'<article class="profile"(.*?)</article>', text, re.S):
        body = m.group(0)
        state = re.search(r'data-state="([^"]*)"', body)
        title = re.search(r"<h3>(.*?)</h3>", body, re.S)
        code = re.search(r"<textarea[^>]*>(.*?)</textarea>", body, re.S)
        ws = re.search(r'<p class="order">(.*?)</p>', body, re.S)
        if not (title and code):
            continue
        cards.append(
            {
                "title": html.unescape(re.sub(r"<[^>]+>", "", title.group(1))).strip(),
                "state": state.group(1) if state else "",
                "code": html.unescape(code.group(1)).strip(),
                "ws": (
                    [w.strip() for w in html.unescape(ws.group(1)).split("→")]
                    if ws
                    else []
                ),
            }
        )
    return (rev.group(1) if rev else "?"), cards


LUA_DECODE = r"""
local ADDON_DIR, SERVER_ROOT = ...
local LUA_DIR = SERVER_ROOT .. '/modules/custom/lua'
package.path = ADDON_DIR .. '/?.lua;' .. package.path
dofile(SERVER_ROOT .. '/scripts/globals/gambits.lua')
xi = rawget(_G, 'xi') or {}
dofile(SERVER_ROOT .. '/scripts/enum/effect.codegen.lua')
dofile(SERVER_ROOT .. '/scripts/enum/mod.codegen.lua')
dofile(SERVER_ROOT .. '/scripts/enum/magic.lua')
dofile(SERVER_ROOT .. '/scripts/enum/job_ability.lua')
xi.msg = { channel = { SYSTEM_3 = 121 } }
xi.settings = { main = {} }
package.preload['modules/custom/lua/squad_rulesets'] = function() return dofile(LUA_DIR .. '/squad_rulesets.lua') end
package.preload['modules/custom/lua/squad_ability_rules'] = function() return dofile(LUA_DIR .. '/squad_ability_rules.lua') end
package.preload['modules/custom/lua/squad_ja_jobs_data'] = function() return dofile(LUA_DIR .. '/squad_ja_jobs_data.lua') end
package.preload['modules/custom/lua/squad_rulesets_store'] = function() return dofile(LUA_DIR .. '/squad_rulesets_store.lua') end
package.preload['modules/custom/lua/squad_rulesets_data'] = function() return { format = 'xifo-ruleset-store', version = 1, sets = {} } end
local G = dofile(LUA_DIR .. '/gambits_squad.lua')
local M = dofile(ADDON_DIR .. '/squad_editor.lua')
M.init({ now = function() return 0 end, queue_command = function() end })
-- (every feature word: the editor only gates its own screens by them; the server's decoder below is the real check)
M._S.server = { version = 99, maxRules = 32, maxLine = 120, maxChunks = 64,
                caps = setmetatable({}, { __index = function() return true end }) }

local KEY_ORDER = { 'id', 'on', 'target', 'include', 'exclude', 'cond', 'cond2', 'conds', 'wake', 'ooc', 'early', 'action', 'retry', 'level' }
local rank = {}
for i, k in ipairs(KEY_ORDER) do rank[k] = i end
local function lit(v)
    if type(v) == 'string' then
        return (string.format('%q', v):gsub('^"', "'"):gsub('"$', "'"))
    elseif type(v) ~= 'table' then
        return tostring(v)
    end
    local parts, seen = {}, {}
    for i = 1, #v do parts[#parts + 1] = lit(v[i]); seen[i] = true end
    local keys = {}
    for k in pairs(v) do if not seen[k] then keys[#keys + 1] = k end end
    table.sort(keys, function(a, b)
        local ra, rb = rank[a] or 99, rank[b] or 99
        if ra ~= rb then return ra < rb end
        return tostring(a) < tostring(b)
    end)
    for _, k in ipairs(keys) do
        assert(type(k) == 'string' and k:match('^[%a_][%w_]*$'), 'unexpected key ' .. tostring(k))
        parts[#parts + 1] = k .. ' = ' .. lit(v[k])
    end
    return '{ ' .. table.concat(parts, ', ') .. ' }'
end

-- one import code -> ok, job, name, { rule texts as Lua }, or false, why
return function(code)
    local res, problems = M.parse_import(code)
    if res == nil then
        return false, table.concat(problems or { '?' }, '; ')
    end
    local d = res.draft
    local out = {}
    for i, row in ipairs(d.rules) do
        local wire = M.encode_rule(row)
        local rule, why = G.decodeRule(wire, i)
        if not rule then
            return false, string.format('rule %d (%s): %s', i, wire, tostring(why))
        end
        out[#out + 1] = lit(rule)
    end
    return true, d.job, d.name, out
end
"""


def parse_title(title):
    # "WHM/BLM EXP 44–75", "WHM/BLM Endgame 75", "PLD/WAR Tank 1–75"
    m = re.match(r"([A-Z]{3})/([A-Z]{3})\s+(.*?)\s+(\d+)(?:\s*[–-]\s*(\d+))?$", title)
    if not m:
        return None
    lo = int(m.group(4))
    hi = int(m.group(5)) if m.group(5) else lo
    return m.group(1), m.group(2), m.group(3), lo, hi


def read_previous(path):
    """{ key: (state, lines text) } of the file written last time (for the report and to keep a good version)."""
    prev, rev = {}, None
    if not os.path.exists(path):
        return prev, rev
    text = open(path, encoding="utf-8").read()
    r = re.search(r"source = '([^']*)'", text)
    rev = r.group(1) if r else None
    for m in re.finditer(
        r"\n        \{ key = '([^']+)'.*?\n            \} \},", text, re.S
    ):
        prev[m.group(1)] = m.group(0)
    return prev, rev


def lua_str(s):
    return "'" + s.replace("\\", "\\\\").replace("'", "\\'") + "'"


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        sys.exit(2)
    html_path, addon_dir, server_root = sys.argv[1], sys.argv[2], sys.argv[3]
    check = "--check" in sys.argv[4:]
    rev, cards = read_cards(html_path)
    rt = lupa.LuaRuntime(unpack_returned_tuples=True)
    decode = rt.execute(
        LUA_DECODE, addon_dir.replace("\\", "/"), server_root.replace("\\", "/")
    )
    out_path = os.path.join(server_root, OUT_REL)
    if (
        "--out" in sys.argv
    ):  # (another checkout to write in; the server root is only read)
        out_path = sys.argv[sys.argv.index("--out") + 1]
    prev, prev_rev = read_previous(out_path)

    blocks, report, seen = [], [], set()
    for c in cards:
        t = parse_title(c["title"])
        if not t:
            report.append(
                "SKIPPED %s: its title does not read as JOB/SUB name levels"
                % c["title"]
            )
            continue
        job, sub, kind, lo, hi = t
        key = "%s/%s %s %d-%d" % (job, sub, kind, lo, hi)
        if key in seen:
            report.append("SKIPPED %s: a second profile with the same name" % key)
            continue
        seen.add(key)
        ok, *rest = decode(c["code"])
        if not ok:
            why = rest[0]
            if key in prev:
                blocks.append(prev[key])
                report.append(
                    "KEPT THE OLD %s: the new code does not read (%s)" % (key, why)
                )
            else:
                report.append("LEFT OUT %s: its code does not read (%s)" % (key, why))
            continue
        cjob, _name, rules = rest
        if cjob != job:
            report.append("LEFT OUT %s: its code is for %s" % (key, cjob))
            continue
        lines = [
            "",
            "        { key = %s, title = %s, job = '%s', sub = '%s', kind = %s, lo = %d, hi = %d, state = %s,"
            % (
                lua_str(key),
                lua_str(c["title"]),
                job,
                sub,
                lua_str(kind),
                lo,
                hi,
                lua_str(c["state"]),
            ),
        ]
        lines.append(
            "            ws = { %s }," % ", ".join(lua_str(w) for w in c["ws"])
        )
        lines.append("            rules = {")
        for i in range(1, len(rules) + 1):
            lines.append("                %s," % rules[i])
        lines.append("            } },")
        block = "\n".join(lines)
        old = prev.get(key)
        if old is None:
            report.append(
                "NEW %s (%d rules%s)"
                % (key, len(rules), ", " + c["state"] if c["state"] else "")
            )
        elif old.strip() != block.strip():
            oldrules = len(re.findall(r"\n                \{", old))
            report.append(
                "CHANGED %s (%d rules, was %d%s)"
                % (key, len(rules), oldrules, ", " + c["state"] if c["state"] else "")
            )
        blocks.append(block)

    for key in prev:
        if key not in seen:
            report.append("GONE %s (no longer in the library)" % key)

    text = "\n".join(
        [
            "-- GENERATED by modules/custom/tools/gen_bots_gambit_library.py from the community Gambit Library page. Do not edit by",
            "-- hand: run the script on the new page. Every rule went through the Gambits editor's reader and the server's decoder.",
            "-- Bots in a party with no real player use these (bots_gambit_library.lua chooses one); everyone else: as before.",
            "return {",
            "    format = 'xifo-bot-library', version = 1, source = %s," % lua_str(rev),
            "    profiles = {",
        ]
        + blocks
        + ["    },", "}", ""]
    )

    print(
        "Library %s: %d profiles read%s"
        % (rev, len(blocks), (" (was %s)" % prev_rev) if prev_rev else "")
    )
    for line in report or ["no change in any profile"]:
        print("  " + line)
    if check:
        return
    with open(out_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print("wrote " + out_path)


if __name__ == "__main__":
    main()
