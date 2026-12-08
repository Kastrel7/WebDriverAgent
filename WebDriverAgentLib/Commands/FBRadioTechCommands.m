#import "FBRadioTechCommands.h"
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <CoreTelephony/CTCarrier.h>
#import "FBRoute.h"
#import "FBRouteRequest.h"
#import "FBResponsePayload.h"

@implementation FBRadioTechCommands

+ (NSArray *)routes {
  return @[
    [[FBRoute GET:@"/wda/radioTech"] respondWithTarget:self action:@selector(handleRadioTech:)],
    [[FBRoute GET:@"/wda/radioTech"].withoutSession respondWithTarget:self action:@selector(handleRadioTech:)],
  ];
}

// Map Apple's constant names to a simple generation string
+ (NSString *)generationFor:(NSString *)rat {
  if (@available(iOS 14.1, *)) {
    if ([rat isEqualToString:CTRadioAccessTechnologyNR])    return @"5G";
    if ([rat isEqualToString:CTRadioAccessTechnologyNRNSA]) return @"5G_NSA";
  }
  if ([rat isEqualToString:CTRadioAccessTechnologyLTE]) return @"4G";
  if ([rat isEqualToString:CTRadioAccessTechnologyWCDMA] ||
      [rat isEqualToString:CTRadioAccessTechnologyHSDPA] ||
      [rat isEqualToString:CTRadioAccessTechnologyHSUPA]) return @"3G";
  if ([rat isEqualToString:CTRadioAccessTechnologyGPRS] ||
      [rat isEqualToString:CTRadioAccessTechnologyEdge]) return @"2G";
  return @"unknown";
}

+ (id<FBResponsePayload>)handleRadioTech:(FBRouteRequest *)request {
  static CTTelephonyNetworkInfo *info;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ info = [[CTTelephonyNetworkInfo alloc] init]; });

  NSDictionary<NSString *, NSString *> *raw = info.serviceCurrentRadioAccessTechnology ?: @{};
  NSMutableDictionary *gens = [NSMutableDictionary dictionary];
  NSString *best = @"none";
  NSArray *order = @[@"none", @"unknown", @"2G", @"3G", @"4G", @"5G_NSA", @"5G"];
  for (NSString *service in raw) {
    NSString *g = [self generationFor:raw[service]];
    gens[service] = g;
    if ([order indexOfObject:g] > [order indexOfObject:best]) best = g;
  }
  return FBResponseWithObject(@{ @"generation": best, @"raw": raw, @"services": gens });
}

@end