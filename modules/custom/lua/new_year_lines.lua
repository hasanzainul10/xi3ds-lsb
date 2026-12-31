-----------------------------------
-- New Year: what people say (XI: Forever Offline)
-----------------------------------
-- Written for this server. {name} = the adventurer, {animal} = the year's animal, {leader} = the family's leader,
-- {zone} = where you are.
-----------------------------------
return
{
    -- town chatter (crowds_chat.lua asks new_year_world.lua for these)
    say =
    {
        'Happy New Year! May the Year of the {animal} treat you kindly.',
        'Have you seen the {animal} family out in the fields? They say it brings luck to trade them something.',
        'I traded a lucky {animal} a crystal and got a New Year\'s Gift. Now which kid do I give it to?',
        'The goblins are racing around on chocobos digging up Tenshodo cards. Goblins! On chocobos!',
        'Akemashite omedetou! Ake and Ome taught me that one.',
        'The moogle stall sells fireworks again. My neighbor set off a Popstar indoors.',
        'Chacharoon in Ru\'Lude wraps gil into New Year\'s Pouches. Very generous cat.',
        'My resolution this year: fewer deaths to goblins. We will see.',
        'I still need Benten. Everyone has Benten except me.',
        'A Galette des Rois for breakfast, a Galette des Rois for lunch... is that a balanced diet?',
    },
    pairs =
    {
        { 'Happy New Year!', 'Happy New Year to you too! Off to chase the {animal} family?' },
        { 'Did you get any Tenshodo cards yet?', 'Two Bishamons. Well, one. The goblin got the other.' },
        { 'What did the lucky {animal} give you?', 'A buff and a funny look. Maybe next time.' },
        { 'Fireworks at the stall again this year!', 'Then I know where my gil is going.' },
        { 'Did the children like your New Year\'s Gift?', 'They gave me a battledore for it. I think I won.' },
    },

    -- a squad mate notices the New Year
    mate =
    {
        'Happy New Year, {name}! Let\'s find that {animal} family and see what luck it has for us.',
        'The Year of the {animal}... I hope it\'s a good one for all of us, {name}.',
        'If we see {leader}, let me trade it something. I could use some luck.',
        'Fireworks tonight, {name}? I\'ll bring the Popstars.',
    },
    -- bot players in a field with a family, or in town
    botField =
    {
        'anyone seen {leader}? where is it walking',
        'got a new years gift from the {animal} lol',
        'trading crystals to the {animal} family, free buffs',
        'goblin took my soil again',
    },
    botTown =
    {
        'happy new year all!!',
        'hny :)',
        'who has a spare benten card',
        'fireworks at the moogle, go go',
    },

    -- the New Year's Day delivery
    boxNote = 'Happy New Year! The Mog House Management Union sent a New Year\'s package to your delivery box.',

    -- the line the chat AIs are told (festival_now.txt)
    now = 'It is the New Year in Vana\'diel, the Year of the {animal}: the lucky {animal} family led by {leader} roams ' ..
        'the fields and gives buffs and gifts to whoever trades it something, goblins on chocobos race adventurers to dig up ' ..
        'Tenshodo cards, and moogles in the nations sell fireworks.',
}
