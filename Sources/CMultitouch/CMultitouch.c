#include "CMultitouch.h"
#include <dlfcn.h>
#include <pthread.h>

// Private MultitouchSupport signatures. The framework is not in the SDK, so every
// symbol is resolved at runtime.
typedef int (*MTContactCallback)(CMTDeviceRef, CMTTouch *, int, double, int);

typedef CFMutableArrayRef (*MTDeviceCreateListFn)(void);
typedef void (*MTRegisterContactFrameCallbackFn)(CMTDeviceRef, MTContactCallback);
typedef void (*MTUnregisterContactFrameCallbackFn)(CMTDeviceRef, MTContactCallback);
typedef int32_t (*MTDeviceStartFn)(CMTDeviceRef, int);
typedef int32_t (*MTDeviceStopFn)(CMTDeviceRef);
typedef bool (*MTDeviceIsRunningFn)(CMTDeviceRef);
typedef int32_t (*MTDeviceGetSensorSurfaceDimensionsFn)(CMTDeviceRef, int *, int *);
typedef int32_t (*MTDeviceGetDeviceIDFn)(CMTDeviceRef, uint64_t *);
typedef bool (*MTDeviceIsBuiltInFn)(CMTDeviceRef);
typedef int32_t (*MTDeviceGetFamilyIDFn)(CMTDeviceRef, int *);
typedef io_service_t (*MTDeviceGetServiceFn)(CMTDeviceRef);
typedef CFTypeRef (*MTActuatorCreateFromDeviceIDFn)(uint64_t);
typedef int32_t (*MTActuatorOpenFn)(CFTypeRef);
typedef int32_t (*MTActuatorCloseFn)(CFTypeRef);
typedef int32_t (*MTActuatorActuateFn)(CFTypeRef, int32_t, uint32_t, float, float);

static MTDeviceCreateListFn pCreateList;
static MTRegisterContactFrameCallbackFn pRegister;
static MTUnregisterContactFrameCallbackFn pUnregister;
static MTDeviceStartFn pStart;
static MTDeviceStopFn pStop;
static MTDeviceIsRunningFn pIsRunning;
static MTDeviceGetSensorSurfaceDimensionsFn pDims;
static MTDeviceGetDeviceIDFn pDeviceID;
static MTDeviceIsBuiltInFn pIsBuiltIn;
static MTDeviceGetFamilyIDFn pFamilyID;
static MTDeviceGetServiceFn pService;
static MTActuatorCreateFromDeviceIDFn pActCreate;
static MTActuatorOpenFn pActOpen;
static MTActuatorCloseFn pActClose;
static MTActuatorActuateFn pActActuate;

static bool gLoaded = false;
static pthread_once_t gOnce = PTHREAD_ONCE_INIT;
static volatile CMTFrameHandler gHandler = NULL;

static void loadOnce(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    if (!h) return;
    pCreateList = (MTDeviceCreateListFn)dlsym(h, "MTDeviceCreateList");
    pRegister = (MTRegisterContactFrameCallbackFn)dlsym(h, "MTRegisterContactFrameCallback");
    pUnregister = (MTUnregisterContactFrameCallbackFn)dlsym(h, "MTUnregisterContactFrameCallback");
    pStart = (MTDeviceStartFn)dlsym(h, "MTDeviceStart");
    pStop = (MTDeviceStopFn)dlsym(h, "MTDeviceStop");
    pIsRunning = (MTDeviceIsRunningFn)dlsym(h, "MTDeviceIsRunning");
    pDims = (MTDeviceGetSensorSurfaceDimensionsFn)dlsym(h, "MTDeviceGetSensorSurfaceDimensions");
    pDeviceID = (MTDeviceGetDeviceIDFn)dlsym(h, "MTDeviceGetDeviceID");
    pIsBuiltIn = (MTDeviceIsBuiltInFn)dlsym(h, "MTDeviceIsBuiltIn");
    pFamilyID = (MTDeviceGetFamilyIDFn)dlsym(h, "MTDeviceGetFamilyID");
    pService = (MTDeviceGetServiceFn)dlsym(h, "MTDeviceGetService");
    pActCreate = (MTActuatorCreateFromDeviceIDFn)dlsym(h, "MTActuatorCreateFromDeviceID");
    pActOpen = (MTActuatorOpenFn)dlsym(h, "MTActuatorOpen");
    pActClose = (MTActuatorCloseFn)dlsym(h, "MTActuatorClose");
    pActActuate = (MTActuatorActuateFn)dlsym(h, "MTActuatorActuate");
    gLoaded = pCreateList && pRegister && pUnregister && pStart && pStop && pDims;
}

bool CMTLoad(void) {
    pthread_once(&gOnce, loadOnce);
    return gLoaded;
}

static int forwardFrame(CMTDeviceRef device, CMTTouch *touches, int count, double timestamp, int frame) {
    (void)frame;
    CMTFrameHandler handler = gHandler;
    if (handler) {
        if (count < 0) count = 0;
        if (count > 32) count = 32;
        handler(device, touches, (int32_t)count, timestamp);
    }
    return 0;
}

void CMTSetFrameHandler(CMTFrameHandler handler) { gHandler = handler; }

int32_t CMTCopyDevices(CMTDeviceRef *out, int32_t max) {
    if (!CMTLoad()) return 0;
    CFMutableArrayRef list = pCreateList();
    if (!list) return 0;
    CFIndex n = CFArrayGetCount(list);
    int32_t written = 0;
    for (CFIndex i = 0; i < n && written < max; i++) {
        CMTDeviceRef dev = (CMTDeviceRef)CFArrayGetValueAtIndex(list, i);
        if (!dev) continue;
        CFRetain(dev);
        out[written++] = dev;
    }
    CFRelease(list);
    return written;
}

void CMTDeviceRelease(CMTDeviceRef device) { CFRelease(device); }

bool CMTDeviceRegisterAndStart(CMTDeviceRef device) {
    if (!CMTLoad()) return false;
    pRegister(device, forwardFrame);
    return pStart(device, 0) == 0;
}

void CMTDeviceStopAndUnregister(CMTDeviceRef device) {
    if (!CMTLoad()) return;
    pUnregister(device, forwardFrame);
    pStop(device);
}

bool CMTDeviceIsRunning(CMTDeviceRef device) {
    return CMTLoad() && pIsRunning ? pIsRunning(device) : false;
}

bool CMTDeviceGetSurfaceSize(CMTDeviceRef device, int32_t *width, int32_t *height) {
    if (!CMTLoad()) return false;
    int w = 0, h = 0;
    pDims(device, &w, &h);
    *width = w;
    *height = h;
    return w > 0 && h > 0;
}

uint64_t CMTDeviceGetID(CMTDeviceRef device) {
    uint64_t value = 0;
    if (CMTLoad() && pDeviceID) pDeviceID(device, &value);
    return value;
}

bool CMTDeviceIsBuiltIn(CMTDeviceRef device) {
    return CMTLoad() && pIsBuiltIn ? pIsBuiltIn(device) : false;
}

int32_t CMTDeviceGetFamilyID(CMTDeviceRef device) {
    int value = 0;
    if (CMTLoad() && pFamilyID) pFamilyID(device, &value);
    return value;
}

io_service_t CMTDeviceGetService(CMTDeviceRef device) {
    return CMTLoad() && pService ? pService(device) : 0;
}

CFTypeRef CMTActuatorCreate(uint64_t deviceID) {
    if (!CMTLoad() || !pActCreate) return NULL;
    return pActCreate(deviceID);
}

bool CMTActuatorOpen(CFTypeRef actuator) {
    return CMTLoad() && pActOpen ? pActOpen(actuator) == 0 : false;
}

void CMTActuatorClose(CFTypeRef actuator) {
    if (CMTLoad() && pActClose) pActClose(actuator);
}

int32_t CMTActuatorActuate(CFTypeRef actuator, int32_t actuationID, uint32_t unknown1, float unknown2, float unknown3) {
    if (!CMTLoad() || !pActActuate) return -1;
    return pActActuate(actuator, actuationID, unknown1, unknown2, unknown3);
}
