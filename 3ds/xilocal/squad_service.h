#pragma once

class Scheduler;

// Starts the Squad and Hardcore service for the client, on port 54290 of
// the in-memory network, on the map's main thread.
void startSquadService(Scheduler& scheduler);
