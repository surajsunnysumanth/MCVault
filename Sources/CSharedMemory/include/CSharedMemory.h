#pragma once
#include <sys/types.h>

/// `shm_open`, which takes a variable number of arguments and so cannot be called from Swift.
int mcv_shm_open(const char *name, int flags, mode_t mode);
