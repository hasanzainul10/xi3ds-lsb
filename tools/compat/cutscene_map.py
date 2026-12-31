"""The actors (NPCs) each cutscene of an older client uses -> res/compatibility/<version>/cutscene_map.bin.

Before an event starts, the older client checks that every actor the event uses is loaded and asks the server for
each missing one (0x016), one at a time, retrying every few seconds. The 2010 PS2 sends nothing else meanwhile, and
the server only answers client datagrams, so a cutscene with 20 actors takes over a minute to start. With these
lists the server sends the actors as soon as it starts the event (src/map/compatibility/cutscene.cpp); an event with
no list works as before.

An event's actors are the NPCs whose block in the zone's event file carries it, in file order (the order the client
checks them), as the older client's own indexes: the server maps them through entity_map.bin like a request, so a
later hint applies without regenerating this file. Kept: events of the zone's own block (zone-ins, trigger areas,
battlefields) with at least one actor, and other events with at least two (an NPC's own events usually list only
that NPC, which is already loaded). The idle event 65534 is kept only when the zone's own block carries it: the
client then also waits for its actors at a zone-in event, so the server sends them along. Only zones entity_map.bin
has are written.

Format: "PS2CUT01", u32 zones, then per zone u16 zone, u32 n, u16 values[n] (the per-zone table of the other maps),
where values holds the zone's events back to back, sorted by event: u16 event, u16 count, u16 actors[count].

    python cutscene_map.py <entity_map.bin> <out cutscene_map.bin>

It reads the older install, so it needs XI_OLD (and XI_OLD_HIGH_SHIFT) as entity_map.py does.
"""

import struct
import sys

from ffxidat import PS2, Install, old_id
from entity_map import event_id
from entity_map_suffix import read_map

MAGIC = b"PS2CUT01"
NONE = 0xFFFF
IDLE_EVENT = (
    0xFFFE  # carried by many actors; only the zone block's one is kept (see above)
)


def blocks(raw):
    """zone event file -> [(UniqueNo, [event numbers])] in file order (layout as in entity_map.events_by_index)"""
    out = []
    if not raw or len(raw) < 8:
        return out
    n = struct.unpack_from("<I", raw, 0)[0]
    if 4 + 4 * n > len(raw):
        return out
    off = 4 + 4 * n
    for size in struct.unpack_from("<%dI" % n, raw, 4):
        blk = raw[off : off + size]
        off += size
        if len(blk) < 8:
            continue
        uid, cnt = struct.unpack_from("<II", blk, 0)
        cnt &= 0xFFFF
        if 8 + 4 * cnt > len(blk):
            continue
        events = struct.unpack_from("<%dH" % cnt, blk, 8 + 2 * cnt)
        out.append((uid, [e for e in events if e != NONE]))
    return out


def event_actors(raw):
    """zone event file -> {event: [actor index, ...]} for the events kept (see above), sorted by event"""
    zone_events, actors = set(), {}
    for uid, events in blocks(raw):
        if uid >> 24 != 1:
            zone_events.update(events)
            continue
        for event in events:
            indexes = actors.setdefault(event, [])
            if uid & 0xFFF not in indexes:
                indexes.append(uid & 0xFFF)
    return {
        e: a
        for e, a in sorted(actors.items())
        if len(a) >= (1 if e in zone_events else 2)
        and (e != IDLE_EVENT or e in zone_events)
    }


def zone_values(lists):
    """{event: [actor index, ...]} -> the zone record's u16 values"""
    values = []
    for event, actors in lists.items():
        values += [event, len(actors)] + actors
    if len(values) > 0x10000:  # the server's limit for one zone record
        raise SystemExit("zone record too long: %d values" % len(values))
    return values


def write_bin(path, zones):
    with open(path, "wb") as f:
        f.write(MAGIC + struct.pack("<I", len(zones)))
        for zone, lists in zones:
            values = zone_values(lists)
            f.write(struct.pack("<HI", zone, len(values)))
            f.write(struct.pack("<%dH" % len(values), *values))


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    map_path, out = sys.argv[1:]
    mapped = {zone: {o for o in m if o != NONE} for zone, m in read_map(map_path)}
    old = Install(PS2)
    zones, events, entries, unmapped = [], 0, 0, 0
    for zone in sorted(mapped):
        lists = event_actors(old.read(old_id(event_id(zone), zone)))
        if not lists:
            continue
        zones.append((zone, lists))
        events += len(lists)
        entries += sum(len(a) for a in lists.values())
        unmapped += sum(1 for a in lists.values() for i in a if i not in mapped[zone])
    write_bin(out, zones)
    print(
        "zones %d, events %d, actors listed %d (%d with no index today) -> %s"
        % (len(zones), events, entries, unmapped, out)
    )


if __name__ == "__main__":
    main()
