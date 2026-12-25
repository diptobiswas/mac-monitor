#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint16_t kelvin;
    uint8_t wear, spare, warning;
} MMStorageHealth;

bool MMReadInternalSSD(MMStorageHealth *result);
// Sampler-owned connection. Start at zero and close it at the end of a live session.
double MMReadM1ProMean(uint32_t *connection);
void MMCloseSMC(uint32_t *connection);

// Reads only a process working directory. No arguments or environment variables.
bool MMWorkingDirectory(int32_t pid, char *out, uint32_t size);
