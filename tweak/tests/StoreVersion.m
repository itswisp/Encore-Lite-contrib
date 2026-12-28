// Run on macOS with clang -fobjc-arc -Wall -Werror -framework Foundation.
#import <Foundation/Foundation.h>
#import <assert.h>
#import "../../shims/common/SystemVersion.h"
static NSString *setting, *channel;
#define EL_PURCHASE_CHANGED channel.UTF8String
#define EL_PURCHASE_PATH setting.fileSystemRepresentation
#define EL_PURCHASE_OWNER getuid()
#import "../installer/EncoreInstaller.m"

@interface FakeSession : NSObject
- (id)dataTaskWithRequest:(NSURLRequest *)request;
- (id)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(id)handler;
@end
@implementation FakeSession
- (id)dataTaskWithRequest:(NSURLRequest *)request { return request; }
- (id)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(id)handler { assert([handler isEqual:@1]); return request; }
@end
@interface StoreSession : FakeSession @end
@implementation StoreSession @end

static NSString *const example = @"Store/1 iOS/16.2 build/20C65";
static void check(NSString *url, NSString *expected) {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod = @"POST";
    NSData *body = [@"unchanged" dataUsingEncoding:NSUTF8StringEncoding];
    req.HTTPBody = body;
    StoreSession *session = [StoreSession new];
    for (int mode = 0; mode < 3; mode++) {
        req.URL = [NSURL URLWithString:mode == 2 ? @"https://example.invalid" : url];
        if (mode == 1) req.allHTTPHeaderFields = @{@"User-Agent":example, @"X-Test":example};
        else {
            [req setValue:example forHTTPHeaderField:@"X-Test"];
            [req setValue:example forHTTPHeaderField:@"user-agent"];
        }
        req.URL = [NSURL URLWithString:url];
        NSURLRequest *original = [req copy];
        assert([[FakeSession new] dataTaskWithRequest:original] == original);
        for (NSURLRequest *sent in @[[session dataTaskWithRequest:original],
                 [session dataTaskWithRequest:original completionHandler:@1]]) {
            if ([expected isEqual:example]) assert(sent == original);
            assert([[sent valueForHTTPHeaderField:@"User-Agent"] isEqual:expected]);
            assert([[sent valueForHTTPHeaderField:@"X-Test"] isEqual:example]);
            assert([sent.HTTPBody isEqual:body] && [sent.URL isEqual:original.URL]);
            assert([[original valueForHTTPHeaderField:@"User-Agent"] isEqual:example]);
        }
    }
    [req setValue:nil forHTTPHeaderField:@"User-Agent"];
    assert([session dataTaskWithRequest:req] == req);
}

int main(void) {
    @autoreleasepool {
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        assert([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:nil]);
        setting = [dir stringByAppendingPathComponent:@"version"];
        NSString *buy = @"https://buy.itunes.apple.com/WebObjects/MZBuy.woa/wa/buyProduct";
        channel = [@"dev.px86.encore-lite.test." stringByAppendingString:NSUUID.UUID.UUIDString];
        assert(!ELAgentVersion());
        assert(!ELUnpackVersion(UINT64_MAX));
        assert(!ELUnpackVersion(0x02120801));
        assert(ELPublishVersion(nil));
        NSString *update = @"https://downloaddispatch.itunes.apple.com/up/updateProduct";
        assert(installPurchaseHeader(StoreSession.class));
        check(update, example);
        check(buy, example);
        assert(!ELPurchaseVersion());
        for (NSString *bad in @[@"", @"0.0", @"018.8", @"18", @"18.", @"18.09", @"18.2.0.1", @"18.2\r\nX:", @"18.8\n", @"a1.2"]) {
            assert(!ELValidVersion(bad));
        }
        for (NSString *version in @[@"18.8", @"18.7.1"]) {
            assert([version writeToFile:setting atomically:YES encoding:NSASCIIStringEncoding error:nil]);
            assert([ELPurchaseVersion() isEqual:version]);
            assert(ELPublishVersion(ELPurchaseVersion()));
            assert([ELAgentVersion() isEqual:version]);
            NSString *expected = [NSString stringWithFormat:@"Store/1 iOS/%@ build/20C65", version];
            check(buy, expected);
            check(update, expected);
            check([update stringByAppendingString:@"?test=1"], expected);
            for (NSString *url in @[@"https://buy.itunes.apple.com/up/updateProduct",
                @"https://downloaddispatch.itunes.apple.com/WebObjects/MZBuy.woa/wa/buyProduct",
                @"https://downloaddispatch.itunes.apple.com/up/updateProduct/extra",
                @"https://downloaddispatch.itunes.apple.com:444/up/updateProduct",
                @"https://downloaddispatch.itunes.apple.com/auth?return=/up/updateProduct",
                @"https://downloaddispatch.itunes.apple.com.evil.invalid/up/updateProduct",
                @"http://downloaddispatch.itunes.apple.com/up/updateProduct"]) check(url, example);
            check(@"https://p25-buy.itunes.apple.com/WebObjects/MZBuy.woa/wa/buyProduct?x=1", expected);
            for (NSString *other in @[@"http://buy.itunes.apple.com/WebObjects/MZBuy.woa/wa/buyProduct",
                @"https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate?return=/WebObjects/MZBuy.woa/wa/buyProduct",
                @"https://buy.itunes.apple.com.evil.invalid/WebObjects/MZBuy.woa/wa/buyProduct",
                @"https://buy.itunes.apple.com:444/WebObjects/MZBuy.woa/wa/buyProduct",
                @"https://amp-api-updates.apps.apple.com/v1/catalog/cn/updates",
                @"https://idmsa.apple.com/appleauth/auth/signin",
                @"https://buy.itunes.apple.com/WebObjects/MZBuy.woa/wa/buyProduct/extra"]) check(other, example);
        }
        assert([@"invalid" writeToFile:setting atomically:YES encoding:NSASCIIStringEncoding error:nil]);
        assert(ELPublishVersion(ELPurchaseVersion()));
        assert(!ELAgentVersion());
        check(buy, example);
        assert(!unlink(EL_PURCHASE_PATH));
        check(buy, example);
        assert(!rmdir(dir.fileSystemRepresentation));
        assert(installEarlyPurchaseHeader(NSMutableURLRequest.class));
        assert(ELPublishVersion(@"18.8"));
        NSString *auth = @"https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/authenticate";
        for (NSUInteger pass = 0; pass < 2; ++pass) {
            NSMutableURLRequest *fresh = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:pass ? update : buy]];
            [fresh setValue:example forHTTPHeaderField:@"User-Agent"];
            assert([[fresh valueForHTTPHeaderField:@"User-Agent"] isEqual:@"Store/1 iOS/18.8 build/20C65"]);
            assert(purchaseCopy(fresh) == fresh);
            NSMutableURLRequest *signin = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:auth]];
            [signin setValue:example forHTTPHeaderField:@"User-Agent"];
            assert([[signin valueForHTTPHeaderField:@"User-Agent"] isEqual:example]);
            assert(purchaseCopy(signin) == signin);
        }
        assert(ELPublishVersion(nil));
        check(buy, example);
        check(update, example);
        assert(ELAppleIdentifier(@"com.apple.AppStoreConnect") && ELAppleIdentifier(@"COM.Apple.x") && !ELAppleIdentifier(@"com.apples.reader") && !ELAppleIdentifier(@1));
        assert(ELVersionNumber(@"16.4") > ELVersionNumber(@"16.3.1") && ELVersionNumber(@"16.3.2") > ELVersionNumber(@"16.3.1") && !ELVersionNumber(@"16.bad"));
        puts("Download and update tests passed");
    }
}
