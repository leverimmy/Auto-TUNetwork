#pragma once
#include <stddef.h>

// Returns the number of response bytes, or -1 on failure.
int wired_get(const char *url, unsigned index, const char *ipv4, int discovery,
              unsigned char *out, size_t capacity);
