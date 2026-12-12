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
