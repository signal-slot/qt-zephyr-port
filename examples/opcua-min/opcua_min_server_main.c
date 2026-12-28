/* opcua-min's server as a program of the host, for native_sim (see
 * CMakeLists.txt): runs until SIGTERM or SIGINT. */
#include "opcua_min_server.h"

#include <signal.h>
#include <stdio.h>

static volatile UA_Boolean s_running = true;

static void stop(int sig)
{
    (void)sig;
    s_running = false;
}

int main(void)
{
    signal(SIGTERM, stop);
    signal(SIGINT, stop);
    UA_Server *server = opcua_min_server_new();
    if (!server) {
        fprintf(stderr, "opcua-min server: cannot set up\n");
        return 1;
    }
    const UA_StatusCode status = UA_Server_run(server, &s_running);
    UA_Server_delete(server);
    return status == UA_STATUSCODE_GOOD ? 0 : 1;
}
