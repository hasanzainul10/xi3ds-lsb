# xi3ds-lsb: LandSandBoat inside a New 3DS

This fork builds the [LandSandBoat](https://github.com/LandSandBoat/server)
FFXI server so that it runs **inside the 3DS client** of
[xi-on-anything](https://github.com/hasanzainul10/xi-on-3dswitch/tree/3ds/local-server).
The point is offline play: on the client's sign-in screen, **Play offline**
starts this server in the same app and signs in to it. There is no PC, no
internet and no database server. It is meant for one player.

**Status: experimental.** It runs on a real New 3DS: the server starts, you
sign in and you play. In the Azahar emulator it makes an account and a
character, enters Bastok Markets and logs out. The game version tested is
**`30251227_0`**.

**Download:** the
[3ds-offline-v0.1 release](https://github.com/hasanzainul10/xi-on-3dswitch/releases/tag/3ds-offline-v0.1)
has the offline CIA and the card folder, with install steps. You don't need
to build anything to play.

The work is on the branch `3ds/lite`, behind build options, so the normal
PC server still builds as before.

## What changed

| Option | What it does |
|---|---|
| `XI_LITE` | Loads data when it is first used: items, cached scripts and zone ID tables. Unloads zones that have been empty for a minute. |
| `XI_SQLITE` | Uses one SQLite file in place of MariaDB. A small shim (`src/common/sqlite`) stands in for MariaDB Connector/C++ and rewrites the MariaDB-only SQL. |
| `XI_3DS` | Builds with devkitARM for the New 3DS. All four servers run in one program. ZeroMQ becomes in-process queues. The lobby speaks no TLS (client and server are one app). LuaJIT runs as an interpreter. `src/common/compat3ds` fills in what libctru lacks. |

The library the client links is `3ds/xilocal` (`xilocal.h`). It starts
login, world, search and map on their own threads from a card folder, on
`127.0.0.1` ports 57231, 57230, 57001, 57002 and 57240. The client's traffic
to them is carried in memory (`src/common/compat3ds/memnet.c`), not through
the 3DS's sockets.

## Building it

You need a New 3DS (or Azahar set to New 3DS). The client also needs its own
data, made from your FFXI install (see xi-on-anything).

1. Build the server library (Docker, from this branch):

   ```sh
   docker build --platform linux/386 -t xi3ds-i386 -f 3ds/i386.Dockerfile 3ds
   docker build -t xi3ds-dkarm -f 3ds/devkitarm.Dockerfile 3ds
   docker volume create xi3ds
   DK="docker run --rm -v xi3ds:/w -v $PWD:/w/src xi3ds-dkarm"
   $DK bash /w/src/3ds/build_luajit.sh /w/3ds-deps/out
   $DK cmake -G Ninja -S /w/src -B /w/build-3ds \
       -DCMAKE_TOOLCHAIN_FILE=/opt/devkitpro/cmake/3DS.cmake \
       -DCMAKE_BUILD_TYPE=Release -DXI_LITE=ON -DXI_SQLITE=ON -DXI_3DS=ON \
       -DXI_3DS_DEPS=/w/3ds-deps/out
   $DK ninja -C /w/build-3ds xiserver_3dsx
   $DK python3 /w/src/3ds/export_xilocal.py /w/build-3ds /w/xilocal-out
   ```

   `xilocal-out` holds `xilocal.h`, the archives and `link.txt`.

2. Make the card folder. `3ds/make_card.sh` copies the scripts and settings,
   packs them into `xi.bundle`, and copies a LandSandBoat database into
   `xi.sqlite`. It reads that database from a MariaDB at host `database`
   (user `xiadmin`, password `password`, as in LandSandBoat's Docker setup),
   so run it on that database's Docker network:

   ```sh
   docker run --rm --platform linux/386 --network <lsb network> \
       -v xi3ds:/w -v $PWD:/w/src -v <lsb navmeshes>:/nav:ro xi3ds-i386 \
       bash /w/src/3ds/make_card.sh /w/card/xiserver /nav <zones> <database>
   ```

   `<zones>` lists the zones whose navmeshes to copy, as `106,235`.
   A last argument of `release`, after `<database>`, leaves out every
   account and character. Copy `/w/card/xiserver` to the card as
   `sdmc:/3ds/xiserver`. The card does not lock the game version.

3. Build the client's offline CIA: in xi-on-anything, branch
   `3ds/local-server`, copy `xilocal-out` to `build/3ds/xilocal`, then run
   `py -3.12 tools/build_3ds.py offline`. It makes
   `build/3ds/xizone_offline.cia`, a title of its own beside the usual app.
   It uses the New 3DS's 124 MB mode. The 178 MB mode does not start on a
   retail console.

4. Install the CIA and start it, then choose **Play offline**. The first
   time it makes the profile "Offline (this 3DS)" and a local account; make
   a character, then enter.

`xiserver.3dsx` (in `/w/build-3ds/xiserver`) runs the servers alone, to test
them without the client. It writes `boot.txt` and `log/` in the card folder.

## If it fails

`sdmc:/3ds/xiserver/log/xilocal.txt` lists each step of the server's start
with its time, and the error that stopped it. The servers' own logs are in
the same folder.

## Known limits

- Made for one player. More than one has not been tried.
- Only game version `30251227_0` is tested.
- Cutscenes are not right yet.
- The first start, and the first time you enter a zone, take a while.
- Closing the game from the HOME menu is not tested.
- Making the card's database still needs a LandSandBoat MariaDB on a PC.
- Content that needs every zone loaded at once (roaming notorious monsters
  such as Dark Ixion) may not behave as on a full server.

## Licence

GPL-3.0, as LandSandBoat. The client's offline CIA links this server, so it
is GPL-3.0 too. The rest of xi-on-anything is MIT.

---

<p align="center">
    <img width="256" height="256" src="res/lsb_logo_circle.png">
    <h1 align="center">LandSandBoat</h1>
</p>

<p align="center">
An open-source server emulator for FFXI.
</p>

<p align="center">
<a href="https://github.com/LandSandBoat/server/actions/workflows/build.yml"><img src="https://github.com/LandSandBoat/server/actions/workflows/build.yml/badge.svg?branch=base"/></a>
<a href="https://github.com/LandSandBoat/server/actions/workflows/test.yml"><img src="https://github.com/LandSandBoat/server/actions/workflows/test.yml/badge.svg?branch=base"/></a>
<a href="https://www.gnu.org/licenses/gpl-3.0"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg"/></a>
<a href="https://github.com/LandSandBoat/server/pulls"><img src="https://img.shields.io/badge/Contributions-welcome-brightgreen.svg?style=flat"/></a>
</p>

## Getting Started

A [quick start guide](https://github.com/LandSandBoat/server/wiki/Quick-Start-Guide), the [frequently asked questions](https://github.com/LandSandBoat/server/wiki/Frequently-Asked-Questions), and a table of "[what works](https://github.com/LandSandBoat/server/wiki/What-Works)" are all available on [our wiki](https://github.com/LandSandBoat/server/wiki).

## Interacting with LandSandBoat

### Crashes, warnings, errors, bugs, gameplay issues, visual issues, etc.

Please create a new issue in the [issues tab](https://github.com/LandSandBoat/server/issues) after searching to see if your issue is already logged.

### Balance discussion, technical discussion, meta discussions, etc.

Discussions are similar to forum posts. Please open a new discussion post in the [discussions tab](https://github.com/LandSandBoat/server/discussions) for less directed and more open-ended conversation than issues.

*If you are encountering an issue, please open an issue and not a discussion!* It's much easier for us to track and you're more likely to get resolution through an issue.

## LICENSE

LandSandBoat is licensed under [GNU GPL v3](https://github.com/LandSandBoat/server/blob/base/LICENSE)

## Thanks

Thanks to all contributors past and present, we wouldn't be here without you!

Thanks to GitHub for hosting us, and for all the CI minutes we use!
