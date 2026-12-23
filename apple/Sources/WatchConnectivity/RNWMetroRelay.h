#import <Foundation/Foundation.h>

#if DEBUG && TARGET_OS_IOS
@interface RNWMetroRelay : NSObject
+ (BOOL)handleMessage:(NSDictionary *)message reply:(void (^)(NSDictionary<NSString *, id> *))reply;
@end
#endif
