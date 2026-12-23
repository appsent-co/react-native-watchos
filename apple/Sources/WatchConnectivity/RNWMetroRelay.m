#import "RNWMetroRelay.h"

#if DEBUG && TARGET_OS_IOS
#import <React/RCTBundleURLProvider.h>
#import <UIKit/UIKit.h>
#import <WatchConnectivity/WatchConnectivity.h>

// Only the paired app's Debug Metro is eligible. The watch supplies an entry
// or refresh cursor, never an origin, arbitrary path, or HTTP headers.
static NSString *const RNWMetroKey = @"__rnw_metro_v1";
static const NSUInteger RNWChunkSize = 40 * 1024;
static const NSUInteger RNWMaxBody = 16 * 1024 * 1024;

@interface RNWMetroRelay () <WCSessionDelegate, NSURLSessionTaskDelegate>
@property (nonatomic, strong) NSURLSession *http;
@property (nonatomic, strong) NSCache<NSString *, NSData *> *transfers;
@property (atomic, copy) NSURL *metroURL;
@end

@implementation RNWMetroRelay

+ (instancetype)shared
{
    static RNWMetroRelay *relay;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        relay = [RNWMetroRelay new];
        relay.transfers = [NSCache new];
        relay.transfers.countLimit = 4;
        relay.transfers.totalCostLimit = RNWMaxBody;
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.URLCache = nil;
        config.HTTPCookieStorage = nil;
        config.URLCredentialStorage = nil;
        config.timeoutIntervalForResource = 15;
        relay.http = [NSURLSession sessionWithConfiguration:config delegate:relay delegateQueue:nil];
    });
    return relay;
}

// The app may never import the JS module. Activate at launch so a watch
// message can also reach a background-launched companion. When JS activates
// RNWWatchConnectivity it takes over and forwards only our reserved messages.
+ (void)load
{
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
        object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!WCSession.isSupported) return;
        WCSession *session = WCSession.defaultSession;
        if (session.delegate) return;
        session.delegate = self.shared;
        [session activateSession];
    }];
}

- (void)session:(WCSession *)session activationDidCompleteWithState:(WCSessionActivationState)state
          error:(NSError *)error {}
- (void)sessionDidBecomeInactive:(WCSession *)session {}
- (void)sessionDidDeactivate:(WCSession *)session { [session activateSession]; }

- (void)session:(WCSession *)session didReceiveMessage:(NSDictionary *)message
   replyHandler:(void (^)(NSDictionary<NSString *, id> *))reply
{
    [RNWMetroRelay handleMessage:message reply:reply];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))complete
{
    complete(nil);
}

+ (BOOL)handleMessage:(NSDictionary *)message reply:(void (^)(NSDictionary<NSString *, id> *))reply
{
    if (!message[RNWMetroKey]) return NO;
    // React Native's URL provider can synchronously probe /status.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self.shared respondTo:message reply:reply];
    });
    return YES;
}

- (void)respondTo:(NSDictionary *)message reply:(void (^)(NSDictionary<NSString *, id> *))reply
{
    NSString *operation = message[RNWMetroKey];
    if ([operation isEqual:@"chunk"]) {
        NSString *token = message[@"token"];
        NSNumber *offset = message[@"offset"];
        NSData *data = [token isKindOfClass:NSString.class] ? [self.transfers objectForKey:token] : nil;
        if (![offset isKindOfClass:NSNumber.class] || offset.unsignedIntegerValue >= data.length) {
            reply(@{@"error": @"Transfer expired"});
            return;
        }
        NSUInteger start = offset.unsignedIntegerValue;
        NSUInteger size = MIN(data.length - start, RNWChunkSize);
        if (start + size == data.length) [self.transfers removeObjectForKey:token];
        reply(@{@"data": [data subdataWithRange:NSMakeRange(start, size)], @"offset": offset});
        return;
    }

    BOOL bundle = [operation isEqual:@"bundle"];
    BOOL refresh = [operation isEqual:@"refresh"];
    NSString *entry = message[@"entry"];
    NSString *client = message[@"id"];
    NSNumber *cursor = message[@"after"];
    NSData *log = message[@"body"];
    BOOL validEntry = [entry isKindOfClass:NSString.class] && entry.length && entry.length <= 512 &&
        ![entry hasPrefix:@"/"] && ![entry containsString:@".."] &&
        [entry rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\\?#%\0"]].location == NSNotFound;
    NSURLComponents *url = [NSURLComponents new];
    if (bundle && validEntry) {
        url.path = [NSString stringWithFormat:@"/%@.bundle", entry];
        url.query = @"platform=watchos&dev=true&minify=false";
    } else if (refresh && (validEntry || ([client isKindOfClass:NSString.class] &&
               [[NSUUID alloc] initWithUUIDString:client] && [cursor isKindOfClass:NSNumber.class]))) {
        url.path = @"/__watchos_refresh";
        NSURLQueryItem *relay = [NSURLQueryItem queryItemWithName:@"relay" value:@"1"];
        url.queryItems = validEntry ? @[relay, [NSURLQueryItem queryItemWithName:@"entry" value:entry]]
            : @[relay, [NSURLQueryItem queryItemWithName:@"id" value:client],
                       [NSURLQueryItem queryItemWithName:@"after" value:cursor.stringValue]];
    } else if ([operation isEqual:@"log"] && [log isKindOfClass:NSData.class] && log.length <= RNWChunkSize) {
        url.path = @"/__watchos_log";
    } else {
        reply(@{@"error": @"Invalid Metro request"});
        return;
    }

    NSURL *server = self.metroURL;
    if (bundle || !server) {
        server = [RCTBundleURLProvider.sharedSettings jsBundleURLForBundleRoot:@"index"];
        if (!server.host.length || ![@[@"http", @"https"] containsObject:server.scheme]) {
            reply(@{@"error": @"Metro unavailable"});
            return;
        }
        self.metroURL = server;
    }
    url.scheme = server.scheme;
    url.host = server.host;
    url.port = server.port;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url.URL];
    if (!bundle) request.HTTPMethod = @"POST";
    if (!bundle && !refresh) {
        request.HTTPBody = log;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    [[self.http dataTaskWithRequest:request completionHandler:^(NSData *body, NSURLResponse *response, NSError *error) {
        if (error || ![response isKindOfClass:NSHTTPURLResponse.class] || body.length > RNWMaxBody) {
            reply(@{@"error": error.localizedDescription ?: @"Invalid Metro response"});
            return;
        }
        NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
        NSData *compressed = body.length > 1024
            ? [body compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZFSE error:nil] : nil;
        NSData *data = compressed ?: body ?: NSData.data;
        NSMutableDictionary *result = [@{
            @"status": @(status), @"length": @(data.length), @"compressed": @(compressed != nil),
            @"data": [data subdataWithRange:NSMakeRange(0, MIN(data.length, RNWChunkSize))]
        } mutableCopy];
        if (bundle) result[@"url"] = request.URL.absoluteString;
        if (data.length > RNWChunkSize) {
            NSString *token = NSUUID.UUID.UUIDString;
            [self.transfers setObject:data forKey:token cost:data.length];
            result[@"token"] = token;
        }
        reply(result);
    }] resume];
}
@end
#endif
