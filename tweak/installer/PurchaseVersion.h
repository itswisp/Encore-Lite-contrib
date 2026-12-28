#pragma once
#import <Foundation/Foundation.h>
#include <sys/stat.h>

#include <notify.h>
#include <fcntl.h>
#include <unistd.h>

// Only a valid, explicitly enabled selection is shared with the daemon.
#ifndef EL_PURCHASE_PATH
#define EL_PURCHASE_PATH "/private/var/tmp/encore-purchase-v1"
#endif
#ifndef EL_PURCHASE_OWNER
#define EL_PURCHASE_OWNER 501
#endif
#ifndef EL_PURCHASE_CHANGED
#define EL_PURCHASE_CHANGED "dev.px86.encore-lite.purchase-version.v1"
#endif
#define EL_DEFAULT_VERSION @"18.8"
static inline BOOL ELValidVersion(NSString *value) {
    if (!value || value.length < 4 || value.length > 8) return NO;
    NSArray<NSString *> *parts = [value componentsSeparatedByString:@"."];
    if (parts.count < 2 || parts.count > 3) return NO;
    for (NSString *part in parts) {
        if (!part.length || part.length > 2 || (part.length > 1 && [part hasPrefix:@"0"])) return NO;
        for (NSUInteger i = 0; i < part.length; ++i) {
            unichar c = [part characterAtIndex:i];
            if (c < '0' || c > '9') return NO;
        }
    }
    return parts.firstObject.integerValue >= 16;
}

static inline NSString *ELPurchaseVersion(void) {
    int fd = open(EL_PURCHASE_PATH, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return nil;
    struct stat file;
    char bytes[9];
    ssize_t count = -1;
    if (!fstat(fd, &file) && S_ISREG(file.st_mode) && file.st_size > 0 && file.st_size < sizeof bytes &&
        file.st_uid == EL_PURCHASE_OWNER && !(file.st_mode & 0022))
        count = read(fd, bytes, sizeof bytes);
    close(fd);
    if (count <= 0 || count != file.st_size) return nil;
    NSString *v = [[NSString alloc] initWithBytes:bytes length:count encoding:NSASCIIStringEncoding];
    return ELValidVersion(v) ? v : nil;
}

// Only the numeric version is published. A notification is never sufficient
// to authorize installer operations. Local installation still checks the file.
static inline uint64_t ELPackVersion(NSString *v) {
    if (!ELValidVersion(v)) return 0;
    NSArray<NSString *> *parts = [v componentsSeparatedByString:@"."];
    return ((uint64_t)parts.count << 24) | ((uint64_t)parts[0].integerValue << 16) |
           ((uint64_t)parts[1].integerValue << 8) | (parts.count == 3 ? parts[2].integerValue : 0);
}

static inline NSString *ELUnpackVersion(uint64_t word) {
    unsigned major = (word >> 16) & 255, minor = (word >> 8) & 255, patch = word & 255;
    if (major < 16 || major > 99 || minor > 99 || patch > 99) return nil;
    if ((word >> 24) == 2 && !patch) return [NSString stringWithFormat:@"%u.%u", major, minor];
    if ((word >> 24) == 3) return [NSString stringWithFormat:@"%u.%u.%u", major, minor, patch];
    return nil;
}

static inline int ELStateToken(void) {
    static int token = -1;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (notify_register_check(EL_PURCHASE_CHANGED, &token) != NOTIFY_STATUS_OK) token = -1;
    });
    return token;
}

static inline NSString *ELAgentVersion(void) {
    uint64_t word = 0;
    int token = ELStateToken();
    return token >= 0 && notify_get_state(token, &word) == NOTIFY_STATUS_OK ? ELUnpackVersion(word) : nil;
}

static inline BOOL ELPublishVersion(NSString *version) {
    int token = ELStateToken();
    uint64_t word = ELPackVersion(version);
    if (token < 0 || notify_set_state(token, word) != NOTIFY_STATUS_OK) return NO;
    uint64_t check = 0;
    if (notify_get_state(token, &check) != NOTIFY_STATUS_OK || check != word) return NO;
    return notify_post(EL_PURCHASE_CHANGED) == NOTIFY_STATUS_OK;
}

// Treat destination and path separately. A return URL in a login query is never a purchase.
static inline BOOL ELStoreTransfer(NSURL *url) {
    if (![url.scheme.lowercaseString isEqual:@"https"] || url.user || url.password ||
        (url.port && url.port.integerValue != 443)) return NO;
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    NSString *host = url.host.lowercaseString;
    if ([host isEqual:@"downloaddispatch.itunes.apple.com"])
        return [parts.percentEncodedPath isEqual:@"/up/updateProduct"];
    if (![parts.percentEncodedPath isEqual:@"/WebObjects/MZBuy.woa/wa/buyProduct"]) return NO;
    if ([host isEqual:@"buy.itunes.apple.com"]) return YES;
    if (![host hasPrefix:@"p"] || ![host hasSuffix:@"-buy.itunes.apple.com"]) return NO;
    NSUInteger end = host.length - @"-buy.itunes.apple.com".length;
    if (end < 2) return NO;
    for (NSUInteger i = 1; i < end; i++) {
        unichar c = [host characterAtIndex:i];
        if (c < '0' || c > '9') return NO;
    }
    return YES;
}

static inline NSString *ELPurchaseAgent(NSString *agent, NSString *version) {
    if (!agent.length || !ELValidVersion(version)) return agent;
    NSRange match = [agent rangeOfString:@"(?<![A-Za-z0-9_])iOS/(16|17)([.][0-9]+){0,2}(?=[[:space:];,)]|$)"
                                options:NSRegularExpressionSearch];
    if (match.location == NSNotFound) return agent;
    return [agent stringByReplacingCharactersInRange:match withString:[@"iOS/" stringByAppendingString:version]];
}
