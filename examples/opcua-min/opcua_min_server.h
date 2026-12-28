/* The OPC UA server of opcua-min: open62541's own server, from the copy
 * that Qt OPC UA bundles (qtopcua/src/3rdparty/open62541). It has two
 * variables in namespace 1: "answer" (Int32, 42, readable and writable)
 * and "counter" (Int32, read only, one more every 100 ms). */
#ifndef OPCUA_MIN_SERVER_H
#define OPCUA_MIN_SERVER_H

#include "open62541.h"

#define OPCUA_MIN_PORT 48400

#ifdef __cplusplus
extern "C" {
#endif
/* A server on OPCUA_MIN_PORT with the two variables, not started yet. */
UA_Server *opcua_min_server_new(void);
#ifdef __cplusplus
}
#endif

#endif
