// Maps every zone's IDs.lua onto a dialogue folder, and reports how many
// numbers move. With a reference scripts folder, from the LSB revision made
// for that dialogue, it also reports how many land on the reference number.
//
//   g++ -std=c++20 -O2 -Isrc/map/lua 3ds/test/textmap_test.cpp
//       src/map/lua/textmap.cpp -o textmap_test
//   ./textmap_test <scripts> <zones.txt> <dialogue folder> [reference]
//
// zones.txt has a "folder number" line for each zone, the number being that
// of its <number>.msg.
#include "textmap.h"

#include <chrono>
#include <cstdio>
#include <fstream>
#include <map>

int main(const int argc, char** argv)
{
    if (argc < 4)
    {
        std::fprintf(stderr, "usage: %s <scripts> <zones.txt> <dialogue> [reference]\n", argv[0]);
        return 2;
    }

    // The saved numbers must read back as they were stored.
    {
        const char* file = "textmap_test.bin";
        std::remove(file);
        const std::vector<uint32_t> numbers{ 1, 70000, 3 };
        textmap::Cache(file).store(235, 100, "source", numbers);
        const textmap::Cache cache(file);
        const bool           same = cache.find(235, 100, "source") == numbers && cache.find(235, 101, "source").empty() &&
                          cache.find(235, 100, "other").empty() && cache.find(236, 100, "source").empty();
        std::remove(file);
        if (!same)
        {
            std::printf("saved numbers: FAILED\n");
            return 1;
        }
        std::printf("saved numbers: ok\n");
    }

    std::ifstream zones(argv[2]);
    std::string   name;
    int           zone    = 0;
    size_t        read    = 0;
    size_t        moved   = 0;
    size_t        checked = 0;
    size_t        right   = 0;
    double        slowest = 0;
    while (zones >> name >> zone)
    {
        const auto source = textmap::readFile(std::string(argv[1]) + "/zones/" + name + "/IDs.lua");
        const auto image  = textmap::readFile(std::string(argv[3]) + "/" + std::to_string(zone) + ".msg");
        if (source.empty() || image.empty())
        {
            continue;
        }

        const auto entries = textmap::readEntries(source);
        const auto start   = std::chrono::steady_clock::now();
        const auto numbers = textmap::mapNumbers(image, entries);
        slowest            = std::max(slowest, std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count());
        if (numbers.size() != entries.size())
        {
            std::printf("%s: not mapped\n", name.c_str());
            continue;
        }

        std::map<std::string, uint32_t> reference;
        if (argc > 4)
        {
            for (const auto& e : textmap::readEntries(textmap::readFile(std::string(argv[4]) + "/zones/" + name + "/IDs.lua")))
            {
                reference[e.key] = e.number;
            }
        }
        for (size_t i = 0; i < entries.size(); ++i)
        {
            ++read;
            moved += numbers[i] != entries[i].number;
            const auto it = reference.find(entries[i].key);
            if (it != reference.end())
            {
                ++checked;
                right += numbers[i] == it->second;
            }
        }
    }

    std::printf("%zu numbers, %zu moved, slowest zone %.0f ms\n", read, moved, slowest * 1000);
    if (checked)
    {
        std::printf("%zu of %zu on the reference number (%.2f%%)\n", right, checked, 100.0 * right / checked);
    }
    return read ? 0 : 1;
}
