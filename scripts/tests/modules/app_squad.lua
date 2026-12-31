-----------------------------------
-- Real paired file requests and native squad handler, isolated database only.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('Companion squad controls', function()
    local app = xi.appGambits
    local player, owner, originalAsks, originalAnswers
    local requestId = 1800000000000

    local function append(text)
        local file = assert(io.open(app.ASKS_PATH, 'ab'))
        assert(file:write(text))
        file:close()
    end

    local function ask(line, expected)
        requestId = requestId + 1
        local who = player:getName()
        local extra = expected and string.format('\t%s', expected) or ''
        append(string.format('%.0f\t%s\t%s%s\n', requestId, who, line, extra))
        app.tick()
        local file = assert(io.open(app.ANSWERS_PATH, 'rb'))
        local rows = {}
        for raw in file:lines() do
            local id, name, text = raw:match('^(%d+)\t([^\t]+)\t(.*)$')
            if tonumber(id) == requestId then
                assert(name == who)
                table.insert(rows, text)
            end
        end

        file:close()
        assert(#rows > 0, string.format('No reply for %s', line))
        return rows
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME, level = 30, job = xi.job.WAR })
        owner = player:getID()
        assert(owner >= 20000000 and owner < 21000000 and #GetSquad(owner) == 0)
        originalAsks, originalAnswers = app.ASKS_PATH, app.ANSWERS_PATH
        app.ASKS_PATH = 'tmp/test_ps2_squad_asks.txt'
        app.ANSWERS_PATH = 'tmp/test_ps2_squad_answers.txt'
        os.remove(app.ASKS_PATH)
        os.remove(app.ANSWERS_PATH)
        app.reset()
        app.online[owner] = player:getName()
        append(string.format('123\t%s\tsquadmates new Stale WAR\t%d\n', player:getName(), owner))
        app.tick()
        assert(#GetSquad(owner) == 0)
    end)

    after_each(function()
        if originalAsks and app.ASKS_PATH == 'tmp/test_ps2_squad_asks.txt' then
            os.remove(app.ASKS_PATH)
            os.remove(app.ANSWERS_PATH)
            app.ASKS_PATH, app.ANSWERS_PATH = originalAsks, originalAnswers
            app.reset()
        end

        if owner and owner >= 20000000 and owner < 21000000 then
            for _, mate in ipairs(GetSquad(owner)) do
                if mate.name == 'Mira' or mate.name == 'Nera' or mate.name == 'Stale' then
                    DeleteSquadMate(owner, mate.slot)
                end
            end
        end
    end)

    it('allows the owner to create, change jobs and rename with fresh readback', function()
        assert(ask('squadmates list', owner)[1] == 'MATES|OK')
        local first = ask('squadmates new Mira WAR', owner)
        assert(first[2] == 'MATES|OK' and first[3] == '.', first[1])
        local mate = assert(GetSquad(owner)[1])
        assert(first[1] == string.format('MATE|1|%d|Mira|WAR|NONE', mate.id), first[1])
        local function edit(action, value, expected)
            local rows = ask(string.format('squadmates %s 1 %d %s', action, mate.id, value), owner)
            assert(rows[1] == string.format('MATE|1|%d|%s', mate.id, expected), rows[1])
            assert(rows[2] == 'MATES|OK' and rows[3] == '.')
        end

        edit('job', 'MNK', 'Mira|MNK|NONE')
        edit('sub', 'WAR', 'Mira|MNK|WAR')
        edit('rename', 'Nera', 'Nera|MNK|WAR')
        edit('sub', 'none', 'Nera|MNK|NONE')
        assert(ask('squadmates list')[1] == string.format('MATE|1|%d|Nera|MNK|NONE', mate.id))
    end)

    it('rejects mismatched Hub characters, stale mates, duplicates and unapproved actions', function()
        assert(ask('squadmates new Mira WAR', owner + 1)[1] == '!offline')
        assert(#GetSquad(owner) == 0)
        ask('squadmates new Mira WAR', owner)
        local mate = assert(GetSquad(owner)[1])
        for _, line in ipairs(
        {
            'squadmates new Mira WAR',
            'squadmates new Other WAR 75',
            'squadmates new Other BAD',
            'squadmates delete 1',
            'squadmates new Bad|name WAR',
            'squad delete 1',
            'squad ruleset 1 4 extra',
            string.format('squadmates rename 1 %d Stale', mate.id + 1),
            string.format('squadmates sub 1 %d WAR', mate.id),
        }) do
            local first = ask(line, owner)[1]
            assert(first:match('^!refused'), string.format('Accepted %s (%s)', line, first))
        end

        local saved = GetSquad(owner)
        assert(#saved == 1 and saved[1].name == 'Mira' and saved[1].id == mate.id)
    end)

    it('accepts the Gambits handshake for the correct online character only', function()
        assert(ask('gsq hello 131', owner + 1)[1] == '!offline')
        local rows = ask('gsq hello 132', owner)
        assert(table.concat(rows, ' '):find('GSQ|132|hello|', 1, true), rows[1])
        assert(rows[#rows] == '.')
        app.online[owner] = nil
        assert(ask('squadmates list', owner)[1] == '!offline')
    end)
end)
