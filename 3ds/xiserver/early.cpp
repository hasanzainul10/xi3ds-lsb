// Catches what stops xiserver before main: an exception that escapes a
// static constructor, or abort(). Both are written to
// sdmc:/3ds/xiserver/boot0.txt, with the caller's address for addr2line.

#include <cstdio>
#include <cstdlib>
#include <exception>
#include <typeinfo>

#include <cxxabi.h>

namespace
{

void note(const char* text)
{
    if (FILE* f = std::fopen("sdmc:/3ds/xiserver/boot0.txt", "a"))
    {
        std::fprintf(f, "%s\n", text);
        std::fclose(f);
    }
}

void onTerminate()
{
    char line[512];
    if (auto* type = abi::__cxa_current_exception_type())
    {
        try
        {
            throw;
        }
        catch (const std::exception& e)
        {
            std::snprintf(line, sizeof(line), "terminate: %s: %s", type->name(), e.what());
        }
        catch (...)
        {
            std::snprintf(line, sizeof(line), "terminate: %s", type->name());
        }
    }
    else
    {
        std::snprintf(line, sizeof(line), "terminate with no exception");
    }
    note(line);
    std::_Exit(1);
}

__attribute__((constructor(101))) void installTerminate()
{
    std::set_terminate(onTerminate);
}

} // namespace

extern "C" void abort()
{
    char line[96];
    std::snprintf(line, sizeof(line), "abort from %p", __builtin_return_address(0));
    note(line);
    std::_Exit(1);
}
