/*
===========================================================================

  Copyright (c) 2024 LandSandBoat Dev Teams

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

#include "debug.h"

// The 3DS has no signals, no debugger to detect and no users: there is
// nothing to set up.

void debug::init()
{
}

bool debug::isRunningUnderDebugger()
{
    return false;
}

bool debug::isUserRoot()
{
    return false;
}

void debug::setCoreDumpsEnabled(bool)
{
}

auto debug::processId() -> int
{
    return 1;
}

auto debug::executablePath() -> Maybe<std::string>
{
    return std::nullopt;
}

auto debug::commandLine() -> Maybe<std::string>
{
    return std::nullopt;
}

auto debug::coreDumpHint() -> Maybe<std::string>
{
    return std::nullopt;
}

auto debug::beginCrashReport() -> bool
{
    return false;
}

void debug::installTerminateHandler()
{
}

void debug::registerMainThread()
{
}

auto debug::captureMainThreadTrace() -> Maybe<cpptrace::stacktrace>
{
    return std::nullopt;
}
