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
} // namespace liteprof

#endif
