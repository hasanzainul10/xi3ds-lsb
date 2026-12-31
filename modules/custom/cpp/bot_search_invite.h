#pragma once

class CCharEntity;
struct GP_CLI_COMMAND_GROUP_SOLICIT_REQ;
struct MapSession;

namespace botinvite
{

// Either module may see the packet first. Bots owns the search result lookup.
// A missing module leaves the original target and all party checks in place.
using Resolve          = auto (*)(MapSession*, CCharEntity*, GP_CLI_COMMAND_GROUP_SOLICIT_REQ&) -> bool;
inline Resolve resolve = nullptr;

} // namespace botinvite
