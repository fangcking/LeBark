#import "QMTouchEngine.h"

#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

#if !__has_feature(objc_arc)
#error QMTouchEngine must be compiled with -fobjc-arc
#endif

// GSEvent 布局（与 iGameGod 的 GSEventProxy 元数据一致：flags@0x08, x1@0x14, sizeX@0x68）。
@interface QMTEGSEventProxy : NSObject {
@public
    unsigned int flags;
    unsigned int type;
    unsigned int ignored1;
    float x1;
    float y1;
    float x2;
    float y2;
    unsigned int ignored2[10];
    unsigned int ignored3[7];
    float sizeX;
    float sizeY;
    float x3;
    float y3;
    unsigned int ignored4[3];
}
@end
@implementation QMTEGSEventProxy
@end

static const unsigned int kQMTEGSEventTypeHand = 3001;      // 0xbb9
static const unsigned int kQMTEGSFlagsActive = 0x3010180;
static const unsigned int kQMTEGSFlagsFinished = 0x1010180;
static const unsigned short kQMTETapFlagFirst = 1 << 0;
static const unsigned short kQMTETapFlagIsTap = 1 << 1;
static const double kQMTETapFlagClearDistance = 2.0;

static char kQMTEFallbackWindowKey;
static char kQMTEFallbackViewKey;

#pragma mark - Ivars

static void *QMTEIvarPointer(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    return ivar ? (char *)(__bridge void *)object + ivar_getOffset(ivar) : NULL;
}

static BOOL QMTEWriteInteger(id object, const char *name, long long value) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!type) return NO;
    void *pointer = (char *)(__bridge void *)object + ivar_getOffset(ivar);
    switch (type[0]) {
        case 'q': case 'Q': case 'l': case 'L': *(long long *)pointer = value; return YES;
        case 'i': case 'I': *(int *)pointer = (int)value; return YES;
        case 's': case 'S': *(short *)pointer = (short)value; return YES;
        default: return NO;
    }
}

static NSTimeInterval QMTETimestamp(void) {
    return [NSProcessInfo processInfo].systemUptime;
}

#pragma mark - Getter hooks

static id (*gQMTEOriginalTouchView)(id, SEL) = NULL;
static id (*gQMTEOriginalTouchWindow)(id, SEL) = NULL;

static id QMTETouchedView(id self, SEL _cmd) {
    return gQMTEOriginalTouchView ? gQMTEOriginalTouchView(self, _cmd) : nil;
}

static id QMTETouchedWindow(id self, SEL _cmd) {
    id real = gQMTEOriginalTouchWindow ? gQMTEOriginalTouchWindow(self, _cmd) : nil;
    return real ?: objc_getAssociatedObject(self, &kQMTEFallbackWindowKey);
}

void QMTEInstallHooks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method m = class_getInstanceMethod([UITouch class], @selector(view));
        if (m) {
            gQMTEOriginalTouchView = (void *)method_setImplementation(m, (IMP)QMTETouchedView);
        }
        m = class_getInstanceMethod([UITouch class], @selector(window));
        if (m) {
            gQMTEOriginalTouchWindow = (void *)method_setImplementation(m, (IMP)QMTETouchedWindow);
        }
    });
}

#pragma mark - Touch

static void QMTESendSetter(id object, NSString *selectorName, id value) {
    SEL sel = NSSelectorFromString(selectorName);
    if ([object respondsToSelector:sel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(object, sel, value);
    }
}

static void QMTESetTouchObject(UITouch *touch, id value, NSString *name, const char *ivarName) {
    if (!value) return;
    Ivar ivar = class_getInstanceVariable(object_getClass(touch), ivarName);
    if (ivar && object_getIvar(touch, ivar) == value) return;
    NSString *cap = name.capitalizedString;
    QMTESendSetter(touch, [NSString stringWithFormat:@"set%@:", cap], value);
    if (ivar && object_getIvar(touch, ivar) == value) return;
    QMTESendSetter(touch, [NSString stringWithFormat:@"_set%@:", cap], value);
    if (ivar && object_getIvar(touch, ivar) == value) return;
    if (ivar) {
        object_setIvar(touch, ivar, value);
        if (object_getIvar(touch, ivar) == value) return;
    }
    @try { [touch setValue:value forKey:name]; } @catch (__unused NSException *e) {}
}

void QMTETouchSetWindowAndView(UITouch *touch, UIWindow *window, UIView *view) {
    if (window) {
        objc_setAssociatedObject(touch, &kQMTEFallbackWindowKey, window, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        QMTESetTouchObject(touch, window, @"window", "_window");
    }
    if (view) {
        objc_setAssociatedObject(touch, &kQMTEFallbackViewKey, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        QMTESetTouchObject(touch, view, @"view", "_view");
    }
}

UITouch *QMTECreateTouch(UIWindow *window, UIView *view, CGPoint windowPoint) {
    UITouch *touch = [[UITouch alloc] init];
    if (!touch) return nil;
    CGPoint *location = QMTEIvarPointer(touch, "_locationInWindow");
    CGPoint *previous = QMTEIvarPointer(touch, "_previousLocationInWindow");
    unsigned short *flags = QMTEIvarPointer(touch, "_touchFlags");
    NSTimeInterval *timestamp = QMTEIvarPointer(touch, "_timestamp");
    if (!location || !previous || !flags || !timestamp) return nil;
    if (!QMTEWriteInteger(touch, "_tapCount", 1) ||
        !QMTEWriteInteger(touch, "_phase", UITouchPhaseBegan)) return nil;
    *location = windowPoint;
    *previous = windowPoint;
    *flags |= kQMTETapFlagFirst | kQMTETapFlagIsTap;
    *timestamp = QMTETimestamp();
    QMTETouchSetWindowAndView(touch, window, view);
    return touch;
}

void QMTETouchSetPhase(UITouch *touch, UITouchPhase phase) {
    NSTimeInterval *timestamp = QMTEIvarPointer(touch, "_timestamp");
    if (timestamp && QMTEWriteInteger(touch, "_phase", phase)) *timestamp = QMTETimestamp();
}

void QMTETouchSetLocation(UITouch *touch, CGPoint windowPoint) {
    CGPoint *location = QMTEIvarPointer(touch, "_locationInWindow");
    CGPoint *previous = QMTEIvarPointer(touch, "_previousLocationInWindow");
    NSTimeInterval *timestamp = QMTEIvarPointer(touch, "_timestamp");
    if (!location || !previous || !timestamp) return;
    *previous = *location;
    *location = windowPoint;
    if (fabs(windowPoint.x - previous->x) > kQMTETapFlagClearDistance ||
        fabs(windowPoint.y - previous->y) > kQMTETapFlagClearDistance) {
        QMTETouchSetTapFlag(touch, NO);
    }
    *timestamp = QMTETimestamp();
}

void QMTETouchSetTapFlag(UITouch *touch, BOOL isTap) {
    unsigned short *flags = QMTEIvarPointer(touch, "_touchFlags");
    if (flags) *flags = (unsigned short)((*flags & ~kQMTETapFlagIsTap) | (isTap ? kQMTETapFlagIsTap : 0));
}

#pragma mark - Event

typedef id (*QMTEEventInitializer)(__attribute__((ns_consumed)) id, SEL, id, id) __attribute__((ns_returns_retained));

UIEvent *QMTECreateEvent(UITouch *touch) {
    Class eventClass = objc_getClass("UITouchesEvent") ?: [UIEvent class];
    SEL initializer = NSSelectorFromString(@"_initWithEvent:touches:");
    if (!class_respondsToSelector(eventClass, initializer)) return nil;
    CGPoint location = [touch locationInView:touch.window];
    CGPoint previous = [touch previousLocationInView:touch.window];
    QMTEGSEventProxy *proxy = [[QMTEGSEventProxy alloc] init];
    proxy->x1 = (float)location.x;
    proxy->y1 = (float)location.y;
    proxy->x2 = (float)previous.x;
    proxy->y2 = (float)previous.y;
    proxy->x3 = (float)location.x;
    proxy->y3 = (float)location.y;
    proxy->sizeX = 1.0f;
    proxy->sizeY = 1.0f;
    BOOL finished = touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled;
    proxy->flags = finished ? kQMTEGSFlagsFinished : kQMTEGSFlagsActive;
    proxy->type = kQMTEGSEventTypeHand;
    UIEvent *event = nil;
    @try {
        event = ((QMTEEventInitializer)objc_msgSend)([eventClass alloc], initializer, proxy, [NSSet setWithObject:touch]);
    } @catch (__unused NSException *e) {
        return nil;
    }
    NSTimeInterval *timestamp = event ? QMTEIvarPointer(event, "_timestamp") : NULL;
    if (timestamp) *timestamp = QMTETimestamp();
    return event;
}
