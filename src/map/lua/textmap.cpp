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

#include "textmap.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <optional>
#include <unordered_map>

namespace textmap
{
namespace
{

// What a line or a quote holds besides words.
constexpr uint8_t HasNumber = 1;
constexpr uint8_t HasName   = 2; // an item, key item or other named thing

struct Text
{
    std::vector<std::string> words; // three letters or more, lower case
    uint8_t                  holds{};
};

struct Candidate
{
    float    score;
    uint32_t line;
    size_t   words; // hash of the line's words
};

PathFn pathFn = nullptr;

// Starts a cache file. Raise the digit when mapNumbers() answers otherwise.
constexpr char CacheMagic[4] = { 'X', 'T', 'M', '1' };

// FNV-1a, the same in every build.
auto hashSource(const std::string_view source) -> uint32_t
{
    uint32_t hash = 0x811c9dc5U;
    for (const char c : source)
    {
        hash = (hash ^ static_cast<uint8_t>(c)) * 0x01000193U;
    }
    return hash;
}

auto isLetter(const char c) -> bool
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

void addWords(const std::string_view text, std::vector<std::string>& words)
{
    std::string word;
    for (size_t i = 0; i <= text.size(); ++i)
    {
        if (i < text.size() && isLetter(text[i]))
        {
            word += static_cast<char>(text[i] | 0x20);
        }
        else
        {
            if (word.size() >= 3)
            {
                words.push_back(word);
            }
            word.clear();
        }
    }
}

// A quote writes placeholders as <item> or <number>. Their names are not in
// the line, but the words of [a/b] choices are.
auto readQuote(const std::string_view comment) -> Text
{
    Text        text;
    std::string plain;
    for (size_t i = 0; i < comment.size(); ++i)
    {
        const auto end = comment[i] == '<' ? comment.find('>', i) : std::string_view::npos;
        if (end == std::string_view::npos)
        {
            plain += comment[i] == '#' ? ' ' : comment[i];
            continue;
        }
        const auto name = comment.substr(i, end - i);
        text.holds |= name.find("number") != std::string_view::npos ? HasNumber : HasName;
        plain += ' ';
        i = end;
    }
    addWords(plain, text.words);
    return text;
}

// A line of the dialogue file, its bytes already decoded. The codes read
// here are the ones platforms/3ds/event.c in xi-on-anything reads.
void readLine(const std::string_view line, Text& text)
{
    text.words.clear();
    text.holds = 0;
    std::string plain(line);
    for (size_t i = 0; i + 1 < plain.size(); ++i)
    {
        const auto code = static_cast<uint8_t>(plain[i]);
        if (code == 0x0A)
        {
            text.holds |= HasNumber;
        }
        else if (code == 0x01)
        {
            text.holds |= HasName;
        }
        else if (code >= 0x0E && code < 0x20)
        {
            // Colours and names take a byte, which may be a letter.
            plain[++i] = ' ';
        }
    }
    addWords(plain, text.words);
}

auto hashWords(const std::vector<std::string>& words) -> size_t
{
    size_t hash = 0;
    for (const auto& word : words)
    {
        hash = hash * 31 + std::hash<std::string>{}(word);
    }
    return hash;
}

auto word32(const std::string_view data, const size_t at) -> uint32_t
{
    uint32_t value = 0;
    for (int i = 3; i >= 0; --i)
    {
        value = value << 8 | static_cast<uint8_t>(data[at + i]);
    }
    return value;
}

// The file is a size word, then offsets and lines XORed with 0x80.
class Dialogue
{
public:
    // Takes the image: a second copy of a large file does not fit the 3DS.
    explicit Dialogue(std::string image)
    : body_(std::move(image))
    {
        if (body_.size() < 8 || (static_cast<uint8_t>(body_[3]) & 0xF0) != 0x10)
        {
            body_.clear();
            return;
        }
        body_.erase(0, 4);
        for (char& c : body_)
        {
            c = static_cast<char>(c ^ 0x80);
        }
        const uint32_t count = word32(body_, 0) / 4;
        if (count == 0 || count > body_.size() / 4)
        {
            return;
        }
        count_ = count;
    }

    auto size() const -> uint32_t
    {
        return count_;
    }

    auto line(const uint32_t n) const -> std::string_view
    {
        const size_t at  = word32(body_, 4 * n);
        const size_t end = n + 1 < count_ ? word32(body_, 4 * (n + 1)) : body_.size();
        if (at >= body_.size() || end < at || end > body_.size())
        {
            return {};
        }
        return std::string_view(body_).substr(at, end - at);
    }

private:
    std::string body_;
    uint32_t    count_{};
};

// Whether every quote is still the words of the line at its own number.
auto allInPlace(const Dialogue& dialogue, const std::vector<Entry>& entries, const std::vector<Text>& quotes) -> bool
{
    Text line;
    for (size_t i = 0; i < entries.size(); ++i)
    {
        if (quotes[i].words.empty())
        {
            continue;
        }
        if (entries[i].number >= dialogue.size())
        {
            return false;
        }
        readLine(dialogue.line(entries[i].number), line);
        if (line.words != quotes[i].words)
        {
            return false;
        }
    }
    return true;
}

auto scoreLine(const Text& quote, const Text& line, const size_t hits, const size_t unique) -> float
{
    const auto& a     = quote.words;
    const auto& b     = line.words;
    size_t      start = 0;
    while (start < a.size() && start < b.size() && a[start] == b[start])
    {
        ++start;
    }
    float score = static_cast<float>(hits) / static_cast<float>(unique);
    score += 0.5f * static_cast<float>(std::min(a.size(), b.size())) / static_cast<float>(std::max({ a.size(), b.size(), size_t{ 1 } }));
    score += 0.5f * static_cast<float>(start) / static_cast<float>(a.size());
    score += a == b ? 2.0f : 0.0f;
    score += quote.holds == line.holds ? 0.25f : 0.0f;
    return score;
}

// The lines that match each quote best, from one pass over the dialogue.
auto findCandidates(const Dialogue& dialogue, const std::vector<Text>& quotes) -> std::vector<std::vector<Candidate>>
{
    // Which quotes hold each word.
    std::unordered_map<std::string, std::vector<uint32_t>> index;
    std::vector<size_t>                                    unique(quotes.size());
    for (uint32_t i = 0; i < quotes.size(); ++i)
    {
        for (const auto& word : quotes[i].words)
        {
            auto& holders = index[word];
            if (holders.empty() || holders.back() != i)
            {
                holders.push_back(i);
                ++unique[i];
            }
        }
    }

    constexpr float Close = 0.05f;

    std::vector<std::vector<Candidate>> found(quotes.size());
    std::vector<float>                  best(quotes.size(), 0.0f);
    std::vector<uint16_t>               hits(quotes.size(), 0);
    std::vector<uint32_t>               touched;
    std::vector<const std::string*>     seen;
    Text                                line;
    for (uint32_t n = 0; n < dialogue.size(); ++n)
    {
        readLine(dialogue.line(n), line);
        seen.clear();
        for (const auto& word : line.words)
        {
            const auto it = index.find(word);
            if (it == index.end() || std::find(seen.begin(), seen.end(), &it->first) != seen.end())
            {
                continue;
            }
            seen.push_back(&it->first);
            for (const uint32_t i : it->second)
            {
                if (hits[i]++ == 0)
                {
                    touched.push_back(i);
                }
            }
        }
        for (const uint32_t i : touched)
        {
            // A match needs four in five of the quote's words.
            if (hits[i] * 5 >= unique[i] * 4)
            {
                const float score = scoreLine(quotes[i], line, hits[i], unique[i]);
                if (score >= best[i] - Close)
                {
                    best[i] = std::max(best[i], score);
                    std::erase_if(found[i], [&](const Candidate& c) { return c.score < best[i] - Close; });
                    found[i].push_back({ score, n, hashWords(line.words) });
                }
            }
            hits[i] = 0;
        }
        touched.clear();
    }
    return found;
}

} // namespace

auto readEntries(const std::string_view source) -> std::vector<Entry>
{
    std::vector<Entry> entries;
    size_t             start = 0;
    while (start < source.size())
    {
        const size_t end  = std::min(source.find('\n', start), source.size());
        auto         line = source.substr(start, end - start);
        start             = end + 1;

        const auto equals = line.find('=');
        const auto dashes = line.find("--");
        if (equals == std::string_view::npos || dashes == std::string_view::npos || dashes < equals)
        {
            continue;
        }
        const auto key    = line.substr(0, equals);
        const auto first  = key.find_first_not_of(" \t");
        const auto last   = key.find_last_not_of(" \t");
        const auto number = std::string(line.substr(equals + 1, dashes - equals - 1));
        char*      rest   = nullptr;
        const auto value  = std::strtoul(number.c_str(), &rest, 10);
        if (first == std::string_view::npos || rest == number.c_str() || std::string_view(rest).find_first_not_of(" \t,") != std::string_view::npos)
        {
            continue;
        }
        auto comment = line.substr(dashes + 2);
        if (!comment.empty() && comment.back() == '\r')
        {
            comment.remove_suffix(1);
        }
        entries.push_back({ std::string(key.substr(first, last - first + 1)), static_cast<uint32_t>(value), std::string(comment) });
    }
    return entries;
}

auto mapNumbers(std::string image, const std::vector<Entry>& entries) -> std::vector<uint32_t>
{
    const Dialogue dialogue(std::move(image));
    if (dialogue.size() == 0)
    {
        return {};
    }

    std::vector<Text>     quotes;
    std::vector<uint32_t> numbers;
    for (const auto& entry : entries)
    {
        quotes.push_back(readQuote(entry.comment));
        numbers.push_back(entry.number);
    }
    if (allInPlace(dialogue, entries, quotes))
    {
        return numbers;
    }

    const auto found = findCandidates(dialogue, quotes);

    // A quote with one match fixes the shift of the numbers around it.
    std::vector<std::pair<uint32_t, int64_t>> sure; // number, shift
    for (size_t i = 0; i < entries.size(); ++i)
    {
        if (found[i].size() == 1)
        {
            sure.emplace_back(entries[i].number, static_cast<int64_t>(found[i][0].line) - entries[i].number);
        }
    }
    std::sort(sure.begin(), sure.end());

    for (size_t i = 0; i < entries.size(); ++i)
    {
        const int64_t number = entries[i].number;
        const auto    after  = std::lower_bound(sure.begin(), sure.end(), std::pair<uint32_t, int64_t>{ entries[i].number, INT64_MIN });

        std::optional<int64_t> shiftBefore;
        std::optional<int64_t> shiftAfter;
        if (after != sure.begin())
        {
            shiftBefore = std::prev(after)->second;
        }
        if (after != sure.end())
        {
            shiftAfter = after->second;
        }

        if (found[i].empty())
        {
            const int64_t moved = number + shiftBefore.value_or(shiftAfter.value_or(0));
            numbers[i]          = static_cast<uint32_t>(std::clamp<int64_t>(moved, 0, dialogue.size() - 1));
            continue;
        }

        const auto distance = [&](const Candidate& c)
        {
            const int64_t shift = static_cast<int64_t>(c.line) - number;
            int64_t       least = std::llabs(shift - shiftBefore.value_or(shiftAfter.value_or(0)));
            if (shiftAfter)
            {
                least = std::min<int64_t>(least, std::llabs(shift - *shiftAfter));
            }
            return least;
        };
        auto pick = std::min_element(found[i].begin(), found[i].end(), [&](const Candidate& a, const Candidate& b)
                                     { return distance(a) < distance(b); });
        // Of neighbouring lines with the same words, the game's own
        // numbers name the first. A number that stayed put is left alone.
        while (pick->line != number && pick != found[i].begin() && std::prev(pick)->line + 1 == pick->line && std::prev(pick)->words == pick->words)
        {
            --pick;
        }
        numbers[i] = pick->line;
    }
    return numbers;
}

auto readFile(const std::string& path) -> std::string
{
    // std::fopen, so the card bundle serves the scripts (3ds/xilocal). The
    // file is read at once: small reads of an SD card are slow.
    std::string data;
    if (FILE* file = std::fopen(path.c_str(), "rb"))
    {
        std::setvbuf(file, nullptr, _IONBF, 0);
        if (std::fseek(file, 0, SEEK_END) == 0)
        {
            const long size = std::ftell(file);
            if (size > 0 && std::fseek(file, 0, SEEK_SET) == 0)
            {
                data.resize(static_cast<size_t>(size));
                if (std::fread(data.data(), 1, data.size(), file) != data.size())
                {
                    data.clear();
                }
            }
        }
        std::fclose(file);
    }
    return data;
}

Cache::Cache(std::string path)
: path_(std::move(path))
{
    const auto data = readFile(path_);
    if (data.size() < sizeof(CacheMagic) || data.compare(0, sizeof(CacheMagic), CacheMagic, sizeof(CacheMagic)) != 0)
    {
        // Missing, or written by another version of the mapping.
        if (FILE* file = std::fopen(path_.c_str(), "wb"))
        {
            std::fwrite(CacheMagic, 1, sizeof(CacheMagic), file);
            std::fclose(file);
        }
        return;
    }

    // Each record: zone, count, dialogue size, source hash, numbers.
    size_t at = sizeof(CacheMagic);
    while (data.size() - at >= 16)
    {
        const uint32_t zone  = word32(data, at);
        const uint32_t count = word32(data, at + 4);
        if (count > (data.size() - at - 16) / 4)
        {
            break;
        }
        Record record{ word32(data, at + 8), word32(data, at + 12), {} };
        at += 16;
        for (uint32_t i = 0; i < count; ++i, at += 4)
        {
            record.numbers.push_back(word32(data, at));
        }
        records_[static_cast<uint16_t>(zone)] = std::move(record);
    }
}

auto Cache::find(const uint16_t zone, const uint32_t dialogueSize, const std::string_view source) const -> std::vector<uint32_t>
{
    const auto it = records_.find(zone);
    if (it == records_.end() || it->second.dialogueSize != dialogueSize || it->second.sourceHash != hashSource(source))
    {
        return {};
    }
    return it->second.numbers;
}

void Cache::store(const uint16_t zone, const uint32_t dialogueSize, const std::string_view source, const std::vector<uint32_t>& numbers)
{
    Record record{ dialogueSize, hashSource(source), numbers };

    std::string bytes;
    const auto  put = [&](const uint32_t value)
    {
        for (int i = 0; i < 4; ++i)
        {
            bytes += static_cast<char>(value >> (8 * i));
        }
    };
    put(zone);
    put(static_cast<uint32_t>(numbers.size()));
    put(record.dialogueSize);
    put(record.sourceHash);
    for (const uint32_t number : numbers)
    {
        put(number);
    }
    // Appended at once: a later record of a zone replaces an earlier one.
    if (FILE* file = std::fopen(path_.c_str(), "ab"))
    {
        std::fwrite(bytes.data(), 1, bytes.size(), file);
        std::fclose(file);
    }
    records_[zone] = std::move(record);
}

void setDialoguePaths(const PathFn paths)
{
    pathFn = paths;
}

auto dialoguePaths() -> PathFn
{
    return pathFn;
}

} // namespace textmap
