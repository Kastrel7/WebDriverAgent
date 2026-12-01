// FBCallStateCommands.m
#import "FBCallStateCommands.h"
#import <CallKit/CallKit.h>
#import "FBRoute.h"
#import "FBRouteRequest.h"
#import "FBResponsePayload.h"

@interface FBCallStateObserver : NSObject <CXCallObserverDelegate>
@property (nonatomic, strong) CXCallObserver *observer;
+ (instancetype)shared;
@end

@implementation FBCallStateObserver
+ (instancetype)shared {
  static FBCallStateObserver *s; static dispatch_once_t once;
  dispatch_once(&once, ^{
    s = [FBCallStateObserver new];
    s.observer = [CXCallObserver new];
    [s.observer setDelegate:s queue:dispatch_queue_create("wda.callstate", DISPATCH_QUEUE_SERIAL)];
  });
  return s;
}
- (void)callObserver:(CXCallObserver *)o callChanged:(CXCall *)call {}
@end

@implementation FBCallStateCommands

+ (NSArray *)routes {
  [FBCallStateObserver shared];   // start observing as soon as WDA starts
  return @[
    [[FBRoute GET:@"/wda/callState"] respondWithTarget:self action:@selector(handleCallState:)],
    [[FBRoute GET:@"/wda/callState"].withoutSession respondWithTarget:self action:@selector(handleCallState:)],
  ];
}

+ (id<FBResponsePayload>)handleCallState:(FBRouteRequest *)request {
  NSString *state = @"callNone";
  BOOL onHold = NO;
  for (CXCall *call in [FBCallStateObserver shared].observer.calls) {
    if (call.hasEnded) continue;
    if (call.isOnHold) onHold = YES;
    if (call.hasConnected)    { state = @"callActive"; }
    else if (call.isOutgoing) { state = @"callOutgoing"; }
    else                      { state = @"callIncoming"; }
  }
  return FBResponseWithObject(@{@"state": state, @"onHold": @(onHold)});
}

@end
