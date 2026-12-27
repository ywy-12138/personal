//
//  IDFV.m
//  LiveContainer
//
//  Created by s s on 2026/4/25.
//
@import Foundation;
@import ObjectiveC;

NSUUID* idForVendorUUID = nil;

NSUUID* getIDFV_hook(NSObject* cur) {
    return idForVendorUUID;
}

void IDFVHookInit(NSUUID* uuid) {
    idForVendorUUID = uuid;
    Class workspaceClass = objc_getClass("LSApplicationWorkspace");
    Method getIDFVOrig = workspaceClass ? class_getInstanceMethod(workspaceClass, @selector(deviceIdentifierForVendor)) : NULL;
    if (getIDFVOrig) {
        method_setImplementation(getIDFVOrig, (IMP)getIDFV_hook);
    }
}
