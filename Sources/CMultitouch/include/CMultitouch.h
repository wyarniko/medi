#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <stdbool.h>
#include <stdint.h>

#pragma clang assume_nonnull begin

// Layout of the private MultitouchSupport contact record (64-bit), as used by
// OpenMultitouchSupport and similar projects.
typedef struct {
    float x;
    float y;
} CMTPoint;

typedef struct {
    CMTPoint position;
    CMTPoint velocity;
} CMTVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;   // stable per finger while it is on the surface
    int32_t state;        // 1..2 hover, 3 make touch, 4 touching, 5 break touch, 6 linger, 7 out of range
    int32_t fingerID;
    int32_t handID;
    CMTVector normalized; // 0..1, origin at the bottom-left of the surface
    float zTotal;
    int32_t field9;
    float angle;
    float majorAxis;
    float minorAxis;
    CMTVector absolute;
    int32_t field14;
    int32_t field15;
    float zDensity;
} CMTTouch;

typedef void *CMTDeviceRef;

/// Called on a MultitouchSupport thread for every frame of every started device.
typedef void (*CMTFrameHandler)(CMTDeviceRef device, const CMTTouch *_Nullable touches, int32_t count, double timestamp);

/// Loads MultitouchSupport.framework and resolves all symbols. Safe to call repeatedly.
bool CMTLoad(void);

/// Sets the single process-wide frame handler. Call before starting devices.
void CMTSetFrameHandler(CMTFrameHandler _Nullable handler);

/// Creates the device list and writes up to `max` retained device refs into `out`.
/// Returns the number written. Release each with CMTDeviceRelease.
int32_t CMTCopyDevices(CMTDeviceRef _Nullable *_Nonnull out, int32_t max);
void CMTDeviceRelease(CMTDeviceRef device);

bool CMTDeviceRegisterAndStart(CMTDeviceRef device);
void CMTDeviceStopAndUnregister(CMTDeviceRef device);
bool CMTDeviceIsRunning(CMTDeviceRef device);

/// Sensor surface size in hundredths of a millimetre.
bool CMTDeviceGetSurfaceSize(CMTDeviceRef device, int32_t *width, int32_t *height);
uint64_t CMTDeviceGetID(CMTDeviceRef device);
bool CMTDeviceIsBuiltIn(CMTDeviceRef device);
int32_t CMTDeviceGetFamilyID(CMTDeviceRef device);
io_service_t CMTDeviceGetService(CMTDeviceRef device);

// Haptic actuator (Force Touch trackpads).
CFTypeRef _Nullable CMTActuatorCreate(uint64_t deviceID) CF_RETURNS_RETAINED;
bool CMTActuatorOpen(CFTypeRef actuator);
void CMTActuatorClose(CFTypeRef actuator);
int32_t CMTActuatorActuate(CFTypeRef actuator, int32_t actuationID, uint32_t unknown1, float unknown2, float unknown3);

#pragma clang assume_nonnull end

#endif
