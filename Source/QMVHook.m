#import "QMVHook.h"
#import <objc/runtime.h>

#if !__has_feature(objc_arc)
#error QMVHook must be compiled with -fobjc-arc
#endif

NSString *const kQMVEnabledKey = @"QMVVersionSpoofEnabled";
NSString *const kQMVVersionKey = @"QMVVersionSpoofVersion";
NSString *const kQMVBuildKey   = @"QMVVersionSpoofBuild";

static id (*gOrigObjectForInfoDictionaryKey)(id, SEL, NSString *) = NULL;
static NSDictionary *(*gOrigInfoDictionary)(id, SEL) = NULL;
static BOOL gInstalled = NO;
// 缓存 mainBundle：hook 已装在 NSBundle 上，hook 内再调 [NSBundle mainBundle] 有重入风险。
static NSBundle *gMainBundle = nil;

@implementation QMVHook

+ (NSUserDefaults *)defaults { return [NSUserDefaults standardUserDefaults]; }

+ (BOOL)isEnabled { return [[self defaults] boolForKey:kQMVEnabledKey]; }
+ (NSString *)configuredVersion {
    NSString *s = [[self defaults] stringForKey:kQMVVersionKey];
    return s.length ? s : nil;
}
+ (NSString *)configuredBuild {
    NSString *s = [[self defaults] stringForKey:kQMVBuildKey];
    return s.length ? s : nil;
}

// 是否应该对某个 key 使用配置值：仅开关打开、有配置、且是 mainBundle。
+ (NSString *)overrideForKey:(NSString *)key bundle:(NSBundle *)bundle {
    if (![self isEnabled] || bundle != gMainBundle) return nil;
    if ([key isEqualToString:@"CFBundleShortVersionString"]) return [self configuredVersion];
    if ([key isEqualToString:@"CFBundleVersion"]) return [self configuredBuild];
    return nil;
}

// 替换后的 objectForInfoDictionaryKey:
static id QMVObjectForInfoDictionaryKey(id self, SEL _cmd, NSString *key) {
    NSString *override = [QMVHook overrideForKey:key bundle:(NSBundle *)self];
    if (override) return override;
    if (gOrigObjectForInfoDictionaryKey) return gOrigObjectForInfoDictionaryKey(self, _cmd, key);
    return nil;
}

// 替换后的 infoDictionary：拿原始字典做可变拷贝，只覆盖版本相关键。
// 注意用原始 IMP 取值，避免走我们自己的 hook 造成重复。
static NSDictionary *QMVInfoDictionary(id self, SEL _cmd) {
    NSDictionary *orig = gOrigInfoDictionary ? gOrigInfoDictionary(self, _cmd) : nil;
    if (!orig || ![QMVHook isEnabled] || (NSBundle *)self != gMainBundle) return orig;
    NSMutableDictionary *m = [orig mutableCopy];
    NSString *v = [QMVHook configuredVersion];
    NSString *b = [QMVHook configuredBuild];
    if (v) m[@"CFBundleShortVersionString"] = v;
    if (b) m[@"CFBundleVersion"] = b;
    return m;
}

+ (BOOL)install {
    if (gInstalled) return YES;
    // 先缓存 mainBundle，再装 hook，避免 hook 内调用 [NSBundle mainBundle] 重入。
    gMainBundle = [NSBundle mainBundle];
    Class cls = [NSBundle class];

    Method m1 = class_getInstanceMethod(cls, @selector(objectForInfoDictionaryKey:));
    if (m1) {
        gOrigObjectForInfoDictionaryKey = (id (*)(id, SEL, NSString *))method_setImplementation(
            m1, (IMP)QMVObjectForInfoDictionaryKey);
    }
    Method m2 = class_getInstanceMethod(cls, @selector(infoDictionary));
    if (m2) {
        gOrigInfoDictionary = (NSDictionary *(*)(id, SEL))method_setImplementation(
            m2, (IMP)QMVInfoDictionary);
    }

    gInstalled = (gOrigObjectForInfoDictionaryKey != NULL && gOrigInfoDictionary != NULL);
    return gInstalled;
}

+ (NSString *)effectiveVersion {
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"(未取到)";
}
+ (NSString *)effectiveBuild {
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"(未取到)";
}

@end
