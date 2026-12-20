/*
 * The lite servers inside a 3DS program: what the client's "Play offline"
 * starts. Login, world, search and map run on their own threads, from the
 * card folder 3ds/make_card.sh makes, on the 57xxx ports:
 *
 *   auth 57231, data 57230, view 57001, search 57002, map 57240
 *
 * The lobby speaks no TLS (common/compat3ds/asio/ssl.hpp).
 */
#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

enum xi_local_state {
	XI_LOCAL_STOPPED = -1, /* stopped with an error, see the status */
	XI_LOCAL_IDLE = 0,
	XI_LOCAL_STARTING = 1,
	XI_LOCAL_READY = 2,
};

/*
 * The player's dialogue files, set before xi_local_start(). path writes a
 * zone's file name to out and returns 1, or 0 for none; the servers call it
 * from their own threads. Each zone's text numbers then follow that file
 * (src/map/lua/textmap.h), whatever game version it is from.
 */
void xi_local_dialogue(int (*path)(int zone, char *out, size_t n));

/*
 * Runs one SQL statement on the player's database file (path, as
 * "sdmc:/3ds/xiserver/xi.sqlite"), before xi_local_start(): the servers
 * hold the file once they run. row is called for each result row with the
 * values as text (NULL for none); a non-zero return stops the statement.
 * Returns 1, or 0 when the servers were started or the statement failed.
 */
int xi_local_sql(const char *path, const char *sql,
		int (*row)(void *user, int n, char **values, char **names),
		void *user);

/*
 * Asks the Forever Offline service one request line (squad_service.h)
 * before the servers start, as a visit to a friend's world needs no world
 * here. It returns at once: 1, or 0 once the servers were started or while
 * a request is answered. The working directory becomes dir. Poll
 * xi_local_answer() for the reply line: 1 when it is in out, 0 while it is
 * worked on, -1 when nothing was asked.
 */
int xi_local_ask(const char *dir, const char *line);
int xi_local_answer(char *out, size_t n);

/*
 * Starts the servers from dir ("sdmc:/3ds/xiserver") and returns at once:
 * 1, or 0 when they were started before or no thread could be made. The
 * process's working directory becomes dir.
 */
int xi_local_start(const char *dir);

int xi_local_state(void);

/* What the servers are doing, a line for a progress screen. */
const char *xi_local_status(void);

#ifdef __cplusplus
}
#endif
