#ifndef SNAKE_SYSTEM_H
#define SNAKE_SYSTEM_H

// Writes the system's current resolver addresses into out as text,
// separated by newlines, and returns how many there are (0 when none
// can be read). It uses the BSD resolver library (resolver(3):
// res_ninit, res_getservers).
int snake_resolvers(char *out, int size);

#endif
