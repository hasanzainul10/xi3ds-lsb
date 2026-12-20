#pragma once

#include <string>

class Scheduler;

// Starts the Squad and Hardcore service for the client, on port 54290 of
// the in-memory network, on the map's main thread.
void startSquadService(Scheduler& scheduler);

// Answers one request line as the service does, while no server runs: the
// client's Visit page before the offline world starts. It blocks for the
// whole trip.
auto squadAsk(const std::string& line) -> std::string;
