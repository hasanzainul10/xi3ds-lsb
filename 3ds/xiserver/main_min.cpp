// xiservermin.3dsx: links like xiserver.3dsx but never starts the server.
// It tells whether a stop comes from loading and static construction or
// from the server's own start.

#include "map/map_application.h"

#include <memory>

extern "C" void xi3ds_platform_init(void);
extern "C" void xi3ds_platform_wait(void);
extern "C" void xi3ds_note(const char* fmt, ...);

// Never true; it keeps the whole server linked in.
volatile bool runServer = false;

int main()
{
    xi3ds_platform_init();
    xi3ds_note("static construction done");
    if (runServer)
    {
        const char* args[] = { "xi_map" };
        auto        app    = std::make_unique<MapApplication>(1, const_cast<char**>(args));
        app->run();
    }
    xi3ds_platform_wait();
    return 0;
}
