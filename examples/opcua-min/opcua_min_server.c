/* See opcua_min_server.h. Plain C, so that tools/check-native-sim.sh can
 * also build it as a program of the host (opcua_min_server_main.c). */
#include "opcua_min_server.h"

#include <string.h>

static UA_Int32 s_counter;

static void addInt32Variable(UA_Server *server, char *id, UA_Int32 value, UA_Byte accessLevel)
{
    UA_VariableAttributes attr = UA_VariableAttributes_default;
    UA_Variant_setScalar(&attr.value, &value, &UA_TYPES[UA_TYPES_INT32]);
    attr.displayName = UA_LOCALIZEDTEXT("en-US", id);
    attr.dataType = UA_TYPES[UA_TYPES_INT32].typeId;
    attr.accessLevel = accessLevel;
    UA_Server_addVariableNode(server, UA_NODEID_STRING(1, id),
                              UA_NODEID_NUMERIC(0, UA_NS0ID_OBJECTSFOLDER),
                              UA_NODEID_NUMERIC(0, UA_NS0ID_ORGANIZES),
                              UA_QUALIFIEDNAME(1, id),
                              UA_NODEID_NUMERIC(0, UA_NS0ID_BASEDATAVARIABLETYPE),
                              attr, NULL, NULL);
}

static void countUp(UA_Server *server, void *data)
{
    (void)data;
    UA_Variant value;
    ++s_counter;
    UA_Variant_setScalar(&value, &s_counter, &UA_TYPES[UA_TYPES_INT32]);
    UA_Server_writeValue(server, UA_NODEID_STRING(1, "counter"), value);
}

UA_Server *opcua_min_server_new(void)
{
    UA_ServerConfig config;
    memset(&config, 0, sizeof(config));
    if (UA_ServerConfig_setMinimal(&config, OPCUA_MIN_PORT, NULL) != UA_STATUSCODE_GOOD)
        return NULL;
    UA_Server *server = UA_Server_newWithConfig(&config);
    if (!server)
        return NULL;
    addInt32Variable(server, "answer", 42, UA_ACCESSLEVELMASK_READ | UA_ACCESSLEVELMASK_WRITE);
    addInt32Variable(server, "counter", 0, UA_ACCESSLEVELMASK_READ);
    UA_Server_addRepeatedCallback(server, countUp, NULL, 100, NULL);
    return server;
}
