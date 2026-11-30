#import "TouchBarPrivate.h"
#import <dlfcn.h>
#import <objc/message.h>

// These selectors and functions are private and have been renamed across macOS releases,
// so everything is looked up at runtime and silently skipped when missing.

static void *DFRFoundation(void) {
    static void *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY);
    });
    return handle;
}

void TBPresentSystemModal(NSTouchBar *touchBar, NSTouchBarItemIdentifier trayIdentifier) {
    Class cls = [NSTouchBar class];
    SEL withPlacement = NSSelectorFromString(@"presentSystemModalTouchBar:placement:systemTrayItemIdentifier:");
    if ([cls respondsToSelector:withPlacement]) {
        ((void (*)(id, SEL, id, long long, id))objc_msgSend)(cls, withPlacement, touchBar, 1, trayIdentifier);
        return;
    }
    SEL modern = NSSelectorFromString(@"presentSystemModalTouchBar:systemTrayItemIdentifier:");
    if ([cls respondsToSelector:modern]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(cls, modern, touchBar, trayIdentifier);
        return;
    }
    SEL legacy = NSSelectorFromString(@"presentSystemModalFunctionBar:systemTrayItemIdentifier:");
    if ([cls respondsToSelector:legacy]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(cls, legacy, touchBar, trayIdentifier);
    }
}

void TBMinimizeSystemModal(NSTouchBar *touchBar) {
    Class cls = [NSTouchBar class];
    for (NSString *name in @[@"minimizeSystemModalTouchBar:", @"minimizeSystemModalFunctionBar:"]) {
        SEL sel = NSSelectorFromString(name);
        if ([cls respondsToSelector:sel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(cls, sel, touchBar);
            return;
        }
    }
}

void TBAddSystemTrayItem(NSTouchBarItem *item) {
    SEL sel = NSSelectorFromString(@"addSystemTrayItem:");
    if ([NSTouchBarItem respondsToSelector:sel]) {
        ((void (*)(id, SEL, id))objc_msgSend)([NSTouchBarItem class], sel, item);
    }
}

void TBSetControlStripPresence(NSTouchBarItemIdentifier identifier, BOOL present) {
    void (*fn)(NSString *, BOOL) = dlsym(DFRFoundation(), "DFRElementSetControlStripPresenceForIdentifier");
    if (fn) fn(identifier, present);
}

void TBShowsCloseBoxWhenFrontMost(BOOL shows) {
    void (*fn)(BOOL) = dlsym(DFRFoundation(), "DFRSystemModalShowsCloseBoxWhenFrontMost");
    if (fn) fn(shows);
}
