#include "snake_system.h"

#include <arpa/inet.h>
#include <netinet/in.h>
#include <resolv.h>
#include <stdlib.h>
#include <string.h>

int snake_resolvers(char *out, int size) {
    if (size <= 0) return 0;
    out[0] = 0;
    res_state state = calloc(1, sizeof(*state));
    if (state == NULL) return 0;
    if (res_ninit(state) != 0) {
        free(state);
        return 0;
    }
    union res_sockaddr_union servers[MAXNS];
    int n = res_getservers(state, servers, MAXNS);
    int count = 0;
    for (int i = 0; i < n; i++) {
        char text[INET6_ADDRSTRLEN] = {0};
        if (servers[i].sin.sin_family == AF_INET) {
            inet_ntop(AF_INET, &servers[i].sin.sin_addr, text, sizeof(text));
        } else if (servers[i].sin6.sin6_family == AF_INET6) {
            inet_ntop(AF_INET6, &servers[i].sin6.sin6_addr, text, sizeof(text));
        }
        if (text[0] == 0) continue;
        if (strlen(out) + strlen(text) + 2 > (size_t)size) break;
        if (count > 0) strcat(out, "\n");
        strcat(out, text);
        count++;
    }
    res_ndestroy(state);
    free(state);
    return count;
}
