/*
 * Timing notes for the lite server on the 3DS. Slow steps go to
 * log/prof.txt, which is written apart from the server log, so a slow
 * card does not make the steps it measures slower.
 */
#pragma once

#ifdef XI_LITE

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <mutex>
#include <string>

namespace liteprof
{
inline void note(const std::string& line)
{
    static std::mutex     lock;
    const std::lock_guard guard(lock);
    if (FILE* f = fopen("log/prof.txt", "a"))
    {
        fprintf(f, "%s\n", line.c_str());
        fclose(f);
    }
}

// Writes a line when the scope took at least limitMs.
class Scope
{
public:
    Scope(std::string what, int64_t limitMs)
    : what_(std::move(what))
    , limit_(limitMs)
    , start_(std::chrono::steady_clock::now())
    {
    }
    ~Scope()
    {
        const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - start_).count();
        if (ms >= limit_)
        {
            note("slow " + std::to_string(ms) + "ms " + what_);
        }
    }

private:
    std::string                           what_;
    int64_t                               limit_;
    std::chrono::steady_clock::time_point start_;
};

// Statements run and the time they took, since the start.
inline std::atomic<uint64_t> sqlCount{ 0 };
inline std::atomic<uint64_t> sqlMicros{ 0 };

// Copies read from the packs (lite_pack.h) and the time they took.
inline std::atomic<uint64_t> packCount{ 0 };
inline std::atomic<uint64_t> packMicros{ 0 };

// Writes one line with the time of each step of a long job, and how much of
// it went to the database and the packs.
class Steps
{
public:
    explicit Steps(const std::string& what)
    : line_("steps " + what + ":")
    , sqlCount_(sqlCount)
    , sqlMicros_(sqlMicros)
    , packCount_(packCount)
    , packMicros_(packMicros)
    , last_(std::chrono::steady_clock::now())
    {
    }

    ~Steps()
    {
        line_ += " | sql " + std::to_string(sqlCount - sqlCount_) + " in " + std::to_string((sqlMicros - sqlMicros_) / 1000) + "ms";
        line_ += ", pack " + std::to_string(packCount - packCount_) + " in " + std::to_string((packMicros - packMicros_) / 1000) + "ms";
        note(line_);
    }

    // Ends the step that began at the last call, or at the start.
    void done(const char* step)
    {
        const auto now = std::chrono::steady_clock::now();
        line_ += std::string(" ") + step + " " + std::to_string(std::chrono::duration_cast<std::chrono::milliseconds>(now - last_).count());
        last_ = now;
    }

private:
    std::string                           line_;
    uint64_t                              sqlCount_;
    uint64_t                              sqlMicros_;
    uint64_t                              packCount_;
    uint64_t                              packMicros_;
    std::chrono::steady_clock::time_point last_;
};

} // namespace liteprof

#endif
