#pragma once

class CBasicPacket;
class CCharEntity;
struct MapSession;

namespace botpearl
{

// The bots module owns the entire exchange. If Hardcore sees the response first, it can dispatch
// that same handler. Missing module or unrelated packet means the normal rules still run.
using Handler                 = auto (*)(MapSession*, CCharEntity*, CBasicPacket&) -> bool;
inline Handler handleResponse = nullptr;

} // namespace botpearl
