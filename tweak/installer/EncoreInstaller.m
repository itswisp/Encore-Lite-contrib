// Only the local installer and download and update headers in appstored need this library.
#import "../AppleApps.h"
#import "PurchaseVersion.h"
#import "../System.h"
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <os/log.h>
#include <unistd.h>

static IMP hook(Class cls, const char *name, id block) {
    Method m = cls ? class_getInstanceMethod(cls, sel_registerName(name)) : NULL;
    return m ? method_setImplementation(m, imp_implementationWithBlock(block)) : NULL;
}

// ------------------------------------------------------------------------------------------------- installing

static BOOL thirdParty(id bundle) {
    SEL s = @selector(identifier);
    NSString *identifier = [bundle respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(bundle, s) : nil;
    return [identifier isKindOfClass:NSString.class] && identifier.length && !ELAppleIdentifier(identifier);
}

// The installer also compares with 2.9.9 to recognize old Apple Watch layouts. That answer has to stay as it is.
static BOOL watchLayoutTest(id version) { return [[version description] isEqual:@"2.9.9"]; }

static BOOL allow(BOOL answer, id bundle, id version, NSError *__autoreleasing *error) {
    if (answer || watchLayoutTest(version) || !thirdParty(bundle) || !ELPurchaseVersion()) return answer;
    if (error) *error = nil;
    return YES;
}

// Whether no app has the identifier of this extension.
static BOOL leftBehind(id bundle) {
    SEL parent = sel_registerName("parentBundleID"), find = sel_registerName("appBundleContainerWithIdentifier:createIfNeeded:created:error:");
    Class containers = objc_getClass("MIBundleContainer");
    if (![containers respondsToSelector:find] || !thirdParty(bundle)) return NO;
    if (![bundle respondsToSelector:parent] || ![((id (*)(id, SEL))objc_msgSend)(bundle, parent) length]) return NO;
    NSMutableArray *names = [NSMutableArray arrayWithObject:((id (*)(id, SEL))objc_msgSend)(bundle, @selector(identifier))];
    SEL signedAs = sel_registerName("codeInfoIdentifier");
    NSString *other = [bundle respondsToSelector:signedAs] ? ((id (*)(id, SEL))objc_msgSend)(bundle, signedAs) : nil;
    if (other.length) [names addObject:other];
    for (NSString *name in names)
        if (((id (*)(id, SEL, id, BOOL, BOOL *, NSError **))objc_msgSend)(containers, find, name, NO, NULL, NULL)) return NO;
    return YES;
}

static void hookInstaller(void) {
    dlopen("/System/Library/PrivateFrameworks/InstalledContentLibrary.framework/InstalledContentLibrary", RTLD_LAZY);
    Class bundle = objc_getClass("MIBundle");
    typedef NSError *__autoreleasing *Error;
    {
        SEL s = sel_registerName("isApplicableToOSVersion:error:");
        __block IMP old = NULL;
        old = hook(bundle, sel_getName(s), ^BOOL(id self, id os, Error error) {
            return allow(((BOOL (*)(id, SEL, id, Error))old)(self, s, os, error), self, os, error);
        });
    }
    {
        SEL s = sel_registerName("isMinimumOSVersion:applicableToOSVersion:error:");
        __block IMP old = NULL;
        old = hook(bundle, sel_getName(s), ^BOOL(id self, id minimum, id os, Error error) {
            return allow(((BOOL (*)(id, SEL, id, id, Error))old)(self, s, minimum, os, error), self, os, error);
        });
    }
    {
        SEL s = sel_registerName("_isMinimumOSVersion:applicableToOSVersion:requiredOS:error:");
        __block IMP old = NULL;
        old = hook(bundle, sel_getName(s), ^BOOL(id self, id minimum, id os, unsigned long long required, Error error) {
            return allow(((BOOL (*)(id, SEL, id, id, unsigned long long, Error))old)(self, s, minimum, os, required, error), self, os, error);
        });
    }
    {   // Extension points that iOS 16 does not know.
        SEL s = sel_registerName("validateBundleMetadataWithError:");
        __block IMP old = NULL;
        old = hook(objc_getClass("MIExtensionKitBundle"), sel_getName(s), ^BOOL(id self, Error error) {
            return allow(((BOOL (*)(id, SEL, Error))old)(self, s, error), self, nil, error);
        });
    }
    {   // An extension whose identifier "is already installed" as an app. The system asks for a data folder of that name, and a program of the
        // extension that was once started by itself leaves one behind: then the app could not be installed again (ChatGPT, issue 5). Only an
        // app that is really there counts.
        SEL s = sel_registerName("hasNoConflictsWithOtherInstalledEntitiesForSigningInfo:error:");
        __block IMP old = NULL;
        old = hook(objc_getClass("MIExecutableBundle"), sel_getName(s), ^BOOL(id self, id signing, Error error) {
            NSError *why = nil;
            if (((BOOL (*)(id, SEL, id, Error))old)(self, s, signing, &why)) return YES;
            if (error) *error = why;
            if (why.code != 81 || ![why.domain isEqual:@"MIInstallerErrorDomain"]) return NO;
            return leftBehind(self) ? allow(NO, self, nil, error) : NO;
        });
    }
    {   // The same on iOS 17, which also says for whom. Passed on as it is, whatever it is.
        SEL s = sel_registerName("hasNoConflictsWithOtherInstalledEntitiesForSigningInfo:forPersona:error:");
        __block IMP old = NULL;
        old = hook(objc_getClass("MIExecutableBundle"), sel_getName(s), ^BOOL(id self, id signing, uintptr_t persona, Error error) {
            NSError *why = nil;
            if (((BOOL (*)(id, SEL, id, uintptr_t, Error))old)(self, s, signing, persona, &why)) return YES;
            if (error) *error = why;
            if (why.code != 81 || ![why.domain isEqual:@"MIInstallerErrorDomain"]) return NO;
            return leftBehind(self) ? allow(NO, self, nil, error) : NO;
        });
    }
}


// A purchase may be rebuilt after confirmation. Cover the direct setter as well
// as the completed request, without changing the device or cached global agent.
static BOOL installEarlyPurchaseHeader(Class cls) {
    SEL setter = @selector(setValue:forHTTPHeaderField:);
    Method method = class_getInstanceMethod(cls, setter);
    if (!method) return NO;
    typedef void (*Setter)(NSMutableURLRequest *, SEL, NSString *, NSString *);
    Setter previous = (Setter)method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^(NSMutableURLRequest *request, NSString *value, NSString *field) {
        if (value.length && field.length && [field caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame &&
            ELStoreTransfer(request.URL)) {
            NSString *updated = ELPurchaseAgent(value, ELAgentVersion());
            if (![updated isEqual:value]) {
                value = updated;
                os_log(OS_LOG_DEFAULT, "ELPurchase: early agent");
            }
        }
        previous(request, setter, value, field);
    });
    class_replaceMethod(cls, setter, replacement, method_getTypeEncoding(method));
    return YES;
}

// Inspect a completed request. The caller can set the URL last, install all
// fields in bulk, or reuse an immutable request. Do not mutate its cached copy.
static NSURLRequest *purchaseCopy(NSURLRequest *input) {
    if (!ELStoreTransfer(input.URL)) {
        if ([input.URL.path hasSuffix:@"/buyProduct"] || [input.URL.path hasSuffix:@"/updateProduct"])
            os_log(OS_LOG_DEFAULT, "ELPurchase: unmatched destination");
        return input;
    }
    NSString *version = ELAgentVersion();
    if (!version) {
        os_log(OS_LOG_DEFAULT, "ELPurchase: disabled or unavailable");
        return input;
    }
    NSString *before = [input valueForHTTPHeaderField:@"User-Agent"];
    if (!before.length) {
        os_log(OS_LOG_DEFAULT, "ELPurchase: missing agent");
        return input;
    }
    NSString *after = ELPurchaseAgent(before, version);
    if ([before isEqual:after]) {
        os_log(OS_LOG_DEFAULT, "ELPurchase: unchanged agent");
        return input;
    }
    NSMutableURLRequest *copy = [input mutableCopy];
    if (!copy) return input;
    [copy setValue:after forHTTPHeaderField:@"User-Agent"];
    if (![[copy valueForHTTPHeaderField:@"User-Agent"] isEqual:after]) return input;
    os_log(OS_LOG_DEFAULT, "ELPurchase: updated agent");
    return copy;
}

typedef id (*StartTask)(id, SEL, NSURLRequest *);
typedef id (*StartTaskWithHandler)(id, SEL, NSURLRequest *, id);

static BOOL installPurchaseHeader(Class session) {
    BOOL ready = NO;
    for (NSString *name in @[@"dataTaskWithRequest:", @"dataTaskWithRequest:completionHandler:"]) {
        SEL sel = NSSelectorFromString(name);
        Method method = session ? class_getInstanceMethod(session, sel) : NULL;
        if (!method) continue;
        IMP original = method_getImplementation(method);
        IMP next;
        if (method_getNumberOfArguments(method) == 3) {
            next = imp_implementationWithBlock(^id(id self, NSURLRequest *request) {
                return ((StartTask)original)(self, sel, purchaseCopy(request));
            });
        } else {
            next = imp_implementationWithBlock(^id(id self, NSURLRequest *request, id handler) {
                return ((StartTaskWithHandler)original)(self, sel, purchaseCopy(request), handler);
            });
        }
        // class_replaceMethod adds an override when inherited. Never patch a superclass.
        class_replaceMethod(session, sel, next, method_getTypeEncoding(method));
        ready = YES;
    }
    return ready;
}

__attribute__((constructor)) static void start(void) {
    @autoreleasepool {
        if (!ELSystemHere()) return;
        const char *name = getprogname();
        if (!strcmp(name, "appstored")) {
            dlopen("/System/Library/PrivateFrameworks/AppleMediaServices.framework/AppleMediaServices", RTLD_LAZY);
            (void)ELStateToken();
            int token;
            notify_register_dispatch(EL_PURCHASE_CHANGED, &token, dispatch_get_main_queue(), ^(int notification) {
                os_log(OS_LOG_DEFAULT, "ELPurchase: settings active=%{public}d", ELAgentVersion() != nil);
            });
            BOOL early = installEarlyPurchaseHeader(NSMutableURLRequest.class);
            os_log(OS_LOG_DEFAULT, "ELPurchase: early installed=%{public}d", early);
            BOOL installed = installPurchaseHeader(NSClassFromString(@"AMSURLSession"));
            os_log(OS_LOG_DEFAULT, "ELPurchase: session installed=%{public}d", installed);
        }
        else if (!strcmp(name, "installd") || !strcmp(name, "installcoordinationd") ||
                 !strcmp(name, "com.apple.MobileInstallationHelperService")) hookInstaller();
    }
}
