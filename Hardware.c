#include "Hardware.h"
#include <CoreFoundation/CFByteOrder.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <math.h>
#include <string.h>
#include <sys/sysctl.h>

bool MMReadInternalSSD(MMStorageHealth *result) {
    io_service_t device = IOServiceGetMatchingService(kIOMainPortDefault,
                                                     IOServiceMatching("IOEmbeddedNVMeBlockDevice"));
    if (!device) return false;
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    IOReturn status = IOCreatePlugInInterfaceForService(device, kIONVMeSMARTUserClientTypeID,
                                                        kIOCFPlugInInterfaceID, &plugin, &score);
    IOObjectRelease(device);
    if (status || !plugin) return false;

    IONVMeSMARTInterface **nvme = NULL;
    bool success = false;
    if ((*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID),
                                  (LPVOID *)&nvme) == 0 && nvme) {
        NVMeSMARTData data = {0};
        if ((*nvme)->SMARTReadData(nvme, &data) == kIOReturnSuccess) {
            result->kelvin = CFSwapInt16LittleToHost(data.TEMPERATURE);
            result->wear = data.PERCENTAGE_USED;
            result->spare = data.AVAILABLE_SPARE;
            result->warning = data.CRITICAL_WARNING;
            success = true;
        }
        (*nvme)->Release(nvme);
    }
    IODestroyPlugInInterface(plugin);
    return success;
}

// Undocumented AppleSMC layout. Only the key metadata and read commands are used.
// Restrict to the chip and core count checked on hardware. Fail closed on ABI changes.
typedef struct {
    uint32_t key;
    uint8_t reserved[24];
    uint32_t length, type;
    uint8_t flags, padding[3], result, status, command, unused;
    uint32_t index;
    uint8_t bytes[32];
} SMCQuery;
_Static_assert(sizeof(SMCQuery) == 80, "SMC query size");

static bool readCelsius(io_connect_t connection, uint32_t key, bool validate, float *out) {
    SMCQuery request = {.key = key, .command = 9}, reply = {0};
    size_t size = sizeof(reply);
    if (validate && (IOConnectCallStructMethod(connection, 2, &request, sizeof(request), &reply, &size) ||
        size != sizeof(reply) || reply.result || reply.length != sizeof(float) || reply.type != 'flt '))
        return false;
    request.command = 5;
    request.length = sizeof(float);
    if (IOConnectCallStructMethod(connection, 2, &request, sizeof(request), &reply, &size) ||
        size != sizeof(reply) || reply.result) return false;
    memcpy(out, reply.bytes, sizeof(float));
    return *out > 0 && *out < 130;
}

static io_connect_t openSMC(void) {
    char chip[64] = {0};
    size_t size = sizeof(chip);
    if (sysctlbyname("machdep.cpu.brand_string", chip, &size, NULL, 0) ||
        strncmp(chip, "Apple M1 Pro", sizeof(chip))) return 0;
    int count = 0;
    size = sizeof(count);
    if (sysctlbyname("hw.ncpu", &count, &size, NULL, 0) || count != 10) return 0;

    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return 0;
    io_connect_t connection = 0;
    IOReturn error = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    return error ? 0 : connection;
}

void MMCloseSMC(uint32_t *connection) {
    if (!connection || !*connection) return;
    IOServiceClose(*connection);
    *connection = 0;
}

double MMReadM1ProMean(uint32_t *connection) {
    if (!connection) return NAN;
    // M1-generation E and P sensors. See github.com/exelban/stats, Modules/Sensors/values.swift.
    static const uint32_t keys[] = {'Tp09','Tp0T','Tp01','Tp05','Tp0D','Tp0H','Tp0L','Tp0P','Tp0X','Tp0b'};
    const size_t count = sizeof(keys) / sizeof(keys[0]);
    // Key types and sizes are immutable for a given SMC session. Read all ten
    // temperatures every time. Reopen a failed existing connection exactly once.
    for (;;) {
        const bool fresh = !*connection;
        if (fresh) *connection = openSMC();
        if (!*connection) return NAN;
        double total = 0;
        for (size_t i = 0; i < count; ++i) {
            float value;
            if (!readCelsius(*connection, keys[i], fresh, &value)) {
                MMCloseSMC(connection);
                break;
            }
            total += value;
        }
        if (*connection) return total / count;
        if (fresh) return NAN;
    }
}

#include <libproc.h>

bool MMWorkingDirectory(int32_t pid, char *out, uint32_t size) {
    struct proc_vnodepathinfo info = {0};
    if (!size || !out || pid <= 0 ||
        proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, sizeof(info)) != sizeof(info))
        return false;
    const char *path = info.pvi_cdir.vip_path;
    return path[0] == '/' && strlcpy(out, path, size) < size;
}
