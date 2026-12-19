// Maps every zone's text numbers when the card is made, so the 3DS only
// reads them from textmap.bin. Mapping a zone there takes seconds and more
// memory than the map server has left once a zone is loaded.
//
//   g++ -std=c++20 -O2 -Isrc/map/lua 3ds/tools/textmap_bake.cpp
//       src/map/lua/textmap.cpp -o textmap_bake
//   ./textmap_bake <scripts> <zones.txt> <dialogue folder> <textmap.bin>
//
// zones.txt has a "folder number" line for each zone. The dialogue folder
// is the card's zones/ folder, with a <number>.msg for each zone.
#include "textmap.h"

#include <cstdio>
#include <fstream>

int main(const int argc, char** argv)
{
    if (argc != 5)
    {
        std::fprintf(stderr, "usage: %s <scripts> <zones.txt> <dialogue> <textmap.bin>\n", argv[0]);
        return 2;
    }

    // Records of an earlier dialogue or IDs.lua would only be skipped.
    std::remove(argv[4]);
    textmap::Cache cache(argv[4]);

    std::ifstream zones(argv[2]);
    std::string   name;
    int           zone   = 0;
    int           stored = 0;
    int           failed = 0;
    while (zones >> name >> zone)
    {
        const auto source = textmap::readFile(std::string(argv[1]) + "/zones/" + name + "/IDs.lua");
        auto       image  = textmap::readFile(std::string(argv[3]) + "/" + std::to_string(zone) + ".msg");
        if (source.empty() || image.empty())
        {
            continue;
        }

        // The 3DS keys a record by the file's size, before decoding.
        const auto size    = static_cast<uint32_t>(image.size());
        const auto entries = textmap::readEntries(source);
        const auto numbers = textmap::mapNumbers(std::move(image), entries);
        if (entries.empty() || numbers.size() != entries.size())
        {
            std::printf("%s: not mapped\n", name.c_str());
            ++failed;
            continue;
        }
        cache.store(static_cast<uint16_t>(zone), size, source, numbers);
        ++stored;
    }

    std::printf("%d zones stored, %d not mapped\n", stored, failed);
    return stored ? 0 : 1;
}
