// Standalone watchOS simulator executable linked against the packaged host.
#import <ReactNativeWatchOSCxx/RNWHermesHost.h>
#import <hermes/hermes.h>
#import "RNWNSDataBuffer.h"
#include <cassert>

static void testOwnedBuffer() {
    auto runtime = facebook::hermes::makeHermesRuntime();
    auto &rt = *runtime;
    static const uint8_t source[] = {1, 2, 3};
    NSData *data = [NSData dataWithBytesNoCopy:const_cast<uint8_t *>(source)
                                       length:sizeof(source) freeWhenDone:NO];
    auto storage = std::make_shared<RNWNSDataBuffer>(data);
    rt.global().setProperty(rt, "ownedBuffer", facebook::jsi::ArrayBuffer(rt, storage));
    rt.evaluateJavaScript(std::make_shared<facebook::jsi::StringBuffer>(
        "new Uint8Array(ownedBuffer)[0] = 42;"), "owned-buffer.js");
    assert(source[0] == 1 && storage->data()[0] == 42);
}

int main() {
    @autoreleasepool {
        testOwnedBuffer();

        // Exercise the real host so a stale XCFramework fails this check too.
        RNWHermesHost *host = [RNWHermesHost new];
        static const char script[] = R"JS(
            if ('WebSocket' in globalThis || '__RNW_ws_connect' in globalThis)
                throw new Error('Unexpected WebSocket support');
            var xhr = new XMLHttpRequest();
            if (xhr.readyState !== XMLHttpRequest.UNSENT)
                throw new Error('Expected an unsent request');
            xhr.open('GET', 'https://example.com/');
            xhr.responseType = 'arraybuffer';
            if (xhr.readyState !== XMLHttpRequest.OPENED || xhr.responseType !== 'arraybuffer')
                throw new Error('Failed to prepare an HTTP request');
        )JS";
        NSData *data = [NSData dataWithBytes:script length:sizeof(script) - 1];
        __block BOOL finished = NO;
        __block NSError *failure = nil;
        [host evaluate:data url:@"networking.js" completion:^(NSError *error) {
            failure = error;
            finished = YES;
        }];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
        while (!finished && deadline.timeIntervalSinceNow > 0) {
            [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:deadline];
        }
        if (!finished || failure) {
            NSLog(@"Host evaluation failed: %@", failure ?: @"timed out");
            return 1;
        }
    }
    return 0;
}
